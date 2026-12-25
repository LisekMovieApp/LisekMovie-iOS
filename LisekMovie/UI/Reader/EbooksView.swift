import SwiftUI

/// One e-book library: search, filter and sort; started books first.
struct EbooksView: View {
    @EnvironmentObject private var app: AppModel
    let library: Library

    private struct Request: Hashable {
        var query = ""
        var filter = EbookFilter.all
        var sort = EbookSort.title
    }

    @State private var request = Request()
    @State private var books: [Ebook]?
    @State private var started: [Ebook] = []
    @State private var failed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                LibrarySubtitle(library: library)
                if !started.isEmpty, request == Request() {
                    MediaRow(title: L.t("ebooks_continue")) {
                        ForEach(started) { book in EbookCard(book: book).frame(width: 118) }
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(EbookFilter.allCases) { f in
                            Chip(title: L.t(f.labelKey), selected: f == request.filter) { request.filter = f }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                if failed {
                    StateView(kind: .failed) { Task { await load(request) } }
                } else if let books {
                    if books.isEmpty {
                        Text(L.t(request.query.isEmpty && request.filter == .all ? "ebooks_empty" : "books_no_results"))
                            .foregroundColor(Theme.textMuted).frame(maxWidth: .infinity).padding(32)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 160), spacing: 12, alignment: .top)], spacing: 18) {
                            ForEach(books) { EbookCard(book: $0) }
                        }
                        .padding(.horizontal, 16)
                    }
                } else {
                    StateView(kind: .loading)
                }
            }
            .padding(.vertical, 12)
        }
        .screen()
        .navigationTitle(library.name ?? "")
        .searchable(text: $request.query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: L.t("ebooks_search"))
        .toolbar {
            Menu {
                Picker(L.t("books_sort"), selection: $request.sort) {
                    ForEach(EbookSort.allCases) { Text(L.t($0.labelKey)).tag($0) }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
            }
            .accessibilityLabel(L.t("books_sort"))
        }
        .task(id: request) {
            if !request.query.isEmpty { try? await Task.sleep(nanoseconds: 350_000_000) }
            if !Task.isCancelled { await load(request) }
        }
        .refreshable { await load(request) }
    }

    private func load(_ r: Request) async {
        failed = false
        do {
            let new = try await app.api.ebooks(library.id, query: r.query, filter: r.filter, sort: r.sort)
            guard r == request else { return }
            books = new
            let all = (try? await app.api.ebooksContinue()) ?? []
            started = all.filter { ($0.libraryId ?? library.id) == library.id }
        } catch {
            if r == request, !Task.isCancelled { failed = true }
        }
    }
}

struct EbookCard: View {
    let book: Ebook

    var body: some View {
        NavigationLink(value: Route.ebook(book.id)) {
            VStack(alignment: .leading, spacing: 4) {
                BookCover(path: book.coverPath)
                Text(book.title ?? "").font(.caption.weight(.medium)).foregroundColor(Theme.textPrimary).lineLimit(2)
                if let author = book.author { Text(author).font(.caption2).foregroundColor(Theme.textMuted).lineLimit(1) }
                if let progress = book.progress { ProgressLine(value: progress) }
                if book.finished == true { Text(L.t("ebooks_filter_read")).font(.caption2).foregroundColor(Theme.gold) }
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
    }
}

/// An upright cover over an icon that shows while there is none.
struct BookCover: View {
    let path: String?

    var body: some View {
        Color.clear
            .aspectRatio(2 / 3, contentMode: .fit)
            .overlay {
                ZStack {
                    Theme.surface
                    Image(systemName: "book.closed").font(.title).foregroundColor(Theme.textSubtle)
                    if path != nil { RemoteImage(path: path) }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
            .accessibilityHidden(true)
    }
}

/// What the reader opens.
struct Reading: Identifiable {
    var detail: EbookDetail
    var file: EbookFile
    var id: String { file.id }
}

/// Page of a book: read, go on, mark as read, its formats.
struct EbookView: View {
    @EnvironmentObject private var app: AppModel
    let id: String
    @State private var reading: Reading?
    @State private var finished: Bool?
    /// Bumped when the reader closes: the page asks for the new place.
    @State private var version = 0

    var body: some View {
        LoadedPage(load: { try await app.api.ebook(id) }) { detail in
            let book = detail.book
            let read = finished ?? detail.progress?.finished ?? book.finished ?? false
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(spacing: 10) {
                        BookCover(path: book.coverPath).frame(maxWidth: 180)
                        Text(book.title ?? "").font(.title2.bold()).multilineTextAlignment(.center).foregroundColor(Theme.textPrimary)
                        Text([book.author, book.series, book.year.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                            .font(.subheadline).foregroundColor(Theme.textMuted).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    if let file = detail.preferredFile {
                        let started = (detail.progress?.fraction ?? 0) > 0 && !read
                        Button { reading = Reading(detail: detail, file: file) } label: {
                            Label(L.t(started ? "ebooks_continue" : "ebooks_read"), systemImage: "book")
                        }
                        .buttonStyle(GoldButtonStyle())
                        if started, let fraction = detail.progress?.fraction {
                            ProgressLine(value: fraction)
                            Text(L.f("ebooks_percent", Int(fraction * 100))).font(.caption).foregroundColor(Theme.textMuted)
                        }
                        Button(L.t(read ? "ebooks_mark_unread" : "ebooks_mark_read")) { mark(detail, file, !read) }.buttonStyle(SoftButtonStyle())
                    }
                    if let text = book.description, !text.isEmpty { Text(text).foregroundColor(Theme.textBody) }
                    if let files = detail.files, !files.isEmpty { formats(detail, files) }
                }
                .padding(16)
            }
        }
        .id(version)
        .fullScreenCover(item: $reading, onDismiss: { version += 1 }) { reading in
            ReaderView(reading: reading).environmentObject(app)
        }
    }

    private func formats(_ detail: EbookDetail, _ files: [EbookFile]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L.t("ebooks_formats")).font(.headline).foregroundColor(Theme.textPrimary)
            ForEach(files) { file in
                Button { reading = Reading(detail: detail, file: file) } label: {
                    HStack {
                        Text((file.format ?? "").uppercased()).font(.subheadline.weight(.semibold))
                        if let size = file.fileSize { Text(Download.sizeText(size)).foregroundColor(Theme.textMuted) }
                        Spacer()
                        Text(L.t(note(file))).font(.caption).foregroundColor(Theme.textMuted)
                    }
                    .foregroundColor(file.opens == nil ? Theme.textSubtle : Theme.textPrimary)
                    .padding(12)
                    .background(Theme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
                }
                .buttonStyle(.plain)
                .disabled(file.opens == nil)
            }
        }
    }

    private func note(_ file: EbookFile) -> String {
        switch file.opens {
        case .comic?: return "ebooks_open_comic"
        case .converted?: return "ebooks_open_converted"
        case nil: return "ebooks_not_here"
        default: return "ebooks_open_reader"
        }
    }

    private func mark(_ detail: EbookDetail, _ file: EbookFile, _ read: Bool) {
        Task {
            do {
                try await app.api.ebookProgress(id, EbookProgressRequest(
                    fileId: detail.progress?.fileId ?? file.id,
                    locator: detail.progress?.locator ?? "",
                    fraction: read ? detail.progress?.fraction ?? 1 : 0,
                    finished: read
                ))
                finished = read
            } catch {
                app.alert = L.t("music_action_failed")
            }
        }
    }
}
