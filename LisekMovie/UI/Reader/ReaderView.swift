import PDFKit
import SwiftUI

/// The look of the reader, kept on this phone.
enum ReaderTheme: String, CaseIterable, Identifiable {
    case dark, sepia, light
    var id: String { rawValue }

    var colors: (background: String, text: String) {
        switch self {
        case .dark: return ("#121212", "#e6e6e6")
        case .sepia: return ("#f4ecd8", "#5b4636")
        case .light: return ("#ffffff", "#1a1a1a")
        }
    }

    static func css(_ theme: ReaderTheme, _ size: Int) -> String {
        let c = theme.colors
        return "html,body{background:\(c.background) !important;color:\(c.text) !important}"
            + "body{font-size:\(size)% !important;line-height:1.6 !important;margin:0 auto !important;"
            + "padding:24px 6% 64px !important;max-width:46em;font-family:Georgia,serif;overflow-wrap:break-word}"
            + "body *{color:inherit !important;background-color:transparent !important}"
            + "img,svg,video{max-width:100% !important;height:auto !important}"
            + "a{color:#b8902e !important}pre{white-space:pre-wrap !important;font-family:inherit}"
    }
}

/// A book open in the reader.
@MainActor
final class BookReader: ObservableObject {
    enum Content {
        case epub(EpubBook)
        /// One HTML page: a text, or a book the server cleaned.
        case page(Data)
        case pdf(PDFDocument)
        case comic(pages: Int, rightToLeft: Bool)
    }

    let api: ApiClient
    let detail: EbookDetail
    let file: EbookFile
    @Published private(set) var content: Content?
    @Published private(set) var failed = false
    /// Chapter of an EPUB, or page of a comic or PDF, from 0.
    @Published var section = 0
    /// Where in the section the next thing shown starts.
    private(set) var start = 0.0
    private(set) var anchor: String?
    /// Place in the section now, 0…1.
    private(set) var inside = 0.0
    @Published private(set) var fraction = 0.0
    @Published private(set) var marks: [EbookAnnotation]
    private var saving: Task<Void, Never>?
    private var saved = ""

    init(_ api: ApiClient, _ reading: Reading) {
        self.api = api
        detail = reading.detail
        file = reading.file
        marks = reading.detail.annotations ?? []
    }

    func load() async {
        failed = false
        do {
            let place = detail.progress?.finished == true ? nil : detail.progress
            // A place saved in another format: only its share of the book is of use.
            let locator = place?.fileId == file.id || place?.fileId == nil ? place?.locator ?? "" : ""
            let share = place?.fraction ?? 0
            switch file.opens {
            case .epub?: try await openBook(file.contentPath, locator, share)
            case .converted?: try await openBook(file.convertedPath, locator, share)
            case .pdf?: try await openPdf(try await api.bookFile(file.contentPath), locator, share)
            case .html?, .text?:
                let data = try await api.bookFile(file.contentPath)
                start = Locator.fraction(locator) ?? share
                let isText = file.opens == .text
                content = .page(isText ? Self.html(text: data) : data)
            case .comic?:
                let info = try await api.comic(file.id)
                let pages = max(info.pages ?? file.pageCount ?? 0, 1)
                section = min(Locator.page(locator) ?? Int((share * Double(pages - 1)).rounded()), pages - 1)
                content = .comic(pages: pages, rightToLeft: info.rightToLeft ?? detail.book.rightToLeft ?? false)
            case nil: failed = true
            }
            fraction = share
        } catch {
            failed = !Task.isCancelled
        }
    }

    private func openBook(_ path: String, _ locator: String, _ share: Double) async throws {
        let data = try await api.bookFile(path)
        // The server makes a PDF of some formats.
        if data.prefix(4) == Data("%PDF".utf8) { return try await openPdf(data, locator, share) }
        guard let book = await Task.detached(operation: { EpubBook(data) }).value else { return failed = true }
        if let n = book.section(cfi: locator) {
            section = n
            start = book.weights.inside(n, share) ?? 0
        } else {
            (section, start) = book.weights.locate(share)
        }
        content = .epub(book)
    }

    private func openPdf(_ data: Data, _ locator: String, _ share: Double) async throws {
        guard let document = PDFDocument(data: data), document.pageCount > 0 else { return failed = true }
        let last = document.pageCount - 1
        section = min(Locator.page(locator) ?? Int((share * Double(last)).rounded()), last)
        content = .pdf(document)
    }

    /// A plain text as a page: nothing in it is markup.
    static func html(text: Data) -> Data {
        let plain = String(decoding: text, as: UTF8.self)
            .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        return Data("<!DOCTYPE html><html><head><meta charset=\"utf-8\"></head><body><pre>\(plain)</pre></body></html>".utf8)
    }

    var sections: Int {
        switch content {
        case .epub(let book)?: return book.sections.count
        case .pdf(let document)?: return document.pageCount
        case .comic(let pages, _)?: return pages
        default: return 1
        }
    }

    // MARK: Moving

    /// Opens a section, at its start or at `inside` of it.
    func go(to section: Int, inside: Double = 0, anchor: String? = nil) {
        guard (0..<sections).contains(section) else { return }
        start = inside
        self.anchor = anchor
        self.section = section
        moved(inside)
    }

    func go(_ mark: EbookAnnotation) {
        guard let locator = mark.locator else { return }
        if case .epub(let book)? = content, let n = book.section(cfi: locator) {
            go(to: n)
        } else if let page = Locator.page(locator) {
            go(to: page)
        } else if let share = Locator.fraction(locator) {
            go(to: 0, inside: share)
        }
    }

    /// The reader is now at `inside` of the open section.
    func moved(_ inside: Double) {
        self.inside = min(max(inside, 0), 1)
        switch content {
        case .epub(let book)?: fraction = book.weights.fraction(section, self.inside)
        case .page?: fraction = self.inside
        case .pdf?, .comic?: fraction = sections > 1 ? Double(section) / Double(sections - 1) : 1
        case nil: return
        }
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if !Task.isCancelled { save() }
        }
    }

    private var locator: String {
        switch content {
        case .epub(let book)?: return Locator.epub(spine: book.sections[section].spine)
        case .page?: return Locator.pos(inside)
        default: return Locator.page(section)
        }
    }

    func save() {
        saving?.cancel()
        guard content != nil else { return }
        let place = locator + String(format: "|%.4f", fraction)
        guard place != saved else { return }
        saved = place
        let request = EbookProgressRequest(fileId: file.id, locator: locator, fraction: fraction, finished: fraction >= 0.995)
        // Not tied to the screen: the last place arrives after the reader closed.
        Task { [api, detail] in try? await api.ebookProgress(detail.book.id, request) }
    }

    func addBookmark() async throws {
        let note = L.f("ebooks_percent", Int(fraction * 100))
        marks.append(try await api.annotate(detail.book.id, AnnotationRequest(locator: locator, note: note)))
    }

    func delete(_ mark: EbookAnnotation) async throws {
        try await api.deleteAnnotation(mark.id)
        marks.removeAll { $0.id == mark.id }
    }
}

struct ReaderView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    let reading: Reading
    @State private var reader: BookReader?

    var body: some View {
        NavigationStack {
            Group {
                if let reader { ReaderContent(reader: reader) } else { ProgressView() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(reading.detail.book.title ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel(L.t("close"))
                }
            }
        }
        .tint(Theme.gold)
        .preferredColorScheme(.dark)
        .task {
            guard reader == nil else { return }
            let new = BookReader(app.api, reading)
            reader = new
            await new.load()
        }
        .onChange(of: phase) { if $0 == .background { reader?.save() } }
        .onDisappear { reader?.save() }
    }
}

private struct ReaderContent: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var reader: BookReader
    @AppStorage("reader_theme") private var theme = ReaderTheme.dark
    @AppStorage("reader_size") private var size = 100
    @State private var listing = false

    var body: some View {
        VStack(spacing: 0) {
            if reader.failed {
                StateView(kind: .failed) { Task { await reader.load() } }
            } else if let content = reader.content {
                page(content).frame(maxWidth: .infinity, maxHeight: .infinity)
                footer(content)
            } else {
                StateView(kind: .loading)
            }
        }
        .screen()
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if reader.content != nil {
                    if isText { look }
                    Button { listing = true } label: { Image(systemName: "list.bullet") }.accessibilityLabel(L.t("ebooks_contents"))
                }
            }
        }
        .sheet(isPresented: $listing) {
            ReaderLists(reader: reader).environmentObject(app).preferredColorScheme(.dark)
        }
    }

    private var isText: Bool {
        switch reader.content {
        case .epub?, .page?: return true
        default: return false
        }
    }

    @ViewBuilder
    private func page(_ content: BookReader.Content) -> some View {
        switch content {
        case .epub(let book):
            BookWebView(
                source: BookWebView.Source(
                    path: book.sections[reader.section].path,
                    read: { book.read($0) }
                ),
                css: ReaderTheme.css(theme, size), start: reader.start, anchor: reader.anchor,
                moved: { reader.moved($0) },
                follow: { path, anchor in
                    if let n = book.section(of: path) { reader.go(to: n, anchor: anchor) }
                }
            )
            .id(reader.section)
        case .page(let html):
            BookWebView(
                source: BookWebView.Source(path: "text.html", read: { $0 == "text.html" ? html : nil }),
                css: ReaderTheme.css(theme, size), start: reader.start, anchor: nil,
                moved: { reader.moved($0) },
                follow: { _, _ in }
            )
        case .pdf(let document):
            PdfPages(document: document, page: reader.section) { page in
                reader.section = page
                reader.moved(0)
            }
        case .comic(let pages, let rightToLeft):
            ComicPages(file: reader.file, pages: pages, rightToLeft: rightToLeft, reader: reader)
        }
    }

    private func footer(_ content: BookReader.Content) -> some View {
        HStack {
            if case .epub = content {
                RoundButton(icon: "chevron.left", label: L.t("books_prev_chapter"), size: 18) { reader.go(to: reader.section - 1) }
                    .disabled(reader.section == 0)
            }
            Spacer()
            switch content {
            case .pdf, .comic: Text(L.f("ebooks_page", reader.section + 1, reader.sections))
            default: Text("\(Int((reader.fraction * 100).rounded()))%")
            }
            Spacer()
            if case .epub = content {
                RoundButton(icon: "chevron.right", label: L.t("books_next_chapter"), size: 18) { reader.go(to: reader.section + 1) }
                    .disabled(reader.section + 1 >= reader.sections)
            }
        }
        .font(.footnote.monospacedDigit())
        .foregroundColor(Theme.textMuted)
        .frame(minHeight: 36)
        .padding(.horizontal, 12)
        .background(Theme.surfaceSunken)
    }

    private var look: some View {
        Menu {
            Button { size = min(size + 10, 220) } label: { Label(L.t("ebooks_larger"), systemImage: "textformat.size.larger") }
            Button { size = max(size - 10, 70) } label: { Label(L.t("ebooks_smaller"), systemImage: "textformat.size.smaller") }
            Picker(L.t("ebooks_look"), selection: $theme) {
                ForEach(ReaderTheme.allCases) { Text(L.t("ebooks_theme_" + $0.rawValue)).tag($0) }
            }
        } label: {
            Image(systemName: "textformat.size")
        }
        .accessibilityLabel(L.t("ebooks_look"))
    }
}

/// Table of contents, bookmarks and notes.
private struct ReaderLists: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var reader: BookReader

    var body: some View {
        NavigationStack {
            List {
                Section(L.t("ebooks_annotations")) {
                    Button { run { try await reader.addBookmark() } } label: { Label(L.t("ebooks_add_bookmark"), systemImage: "bookmark") }
                    if reader.marks.isEmpty { Text(L.t("ebooks_no_annotations")).foregroundColor(Theme.textMuted) }
                    ForEach(reader.marks) { mark in
                        Button {
                            reader.go(mark)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L.t("ebooks_kind_" + kind(mark))).font(.caption).foregroundColor(Theme.gold)
                                if let quote = mark.quote { Text(quote).foregroundColor(Theme.textPrimary).lineLimit(3) }
                                if let note = mark.note { Text(note).foregroundColor(Theme.textBody).lineLimit(3) }
                            }
                        }
                        .swipeActions { Button(L.t("delete"), role: .destructive) { run { try await reader.delete(mark) } } }
                    }
                }
                if case .epub(let book)? = reader.content, !book.contents.isEmpty {
                    Section(L.t("ebooks_contents")) {
                        ForEach(Array(book.contents.enumerated()), id: \.offset) { _, entry in
                            Button {
                                reader.go(to: entry.section, anchor: entry.anchor)
                                dismiss()
                            } label: {
                                Text(entry.label)
                                    .foregroundColor(entry.section == reader.section ? Theme.gold : Theme.textPrimary)
                                    .padding(.leading, CGFloat(min(entry.depth, 4)) * 16)
                            }
                        }
                    }
                }
            }
            .navigationTitle(L.t("ebooks_contents"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(L.t("close")) { dismiss() } }
        }
    }

    private func kind(_ mark: EbookAnnotation) -> String {
        ["bookmark", "highlight", "note"].first { $0 == mark.kind } ?? "note"
    }

    private func run(_ action: @escaping () async throws -> Void) {
        Task {
            do { try await action() } catch { app.alert = L.t("music_action_failed") }
        }
    }
}
