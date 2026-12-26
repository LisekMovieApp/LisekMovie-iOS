import SwiftUI

/// One audiobook library: search, filter and sort; started books first.
struct AudiobooksView: View {
    @EnvironmentObject private var app: AppModel
    let library: Library

    private struct Request: Hashable {
        var query = ""
        var filter = BookFilter.all
        var sort = BookSort.title
    }

    @State private var request = Request()
    @State private var books: [Audiobook]?
    @State private var started: [Audiobook] = []
    @State private var failed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                LibrarySubtitle(library: library)
                if !started.isEmpty, request == Request() {
                    MediaRow(title: L.t("books_continue_listening")) {
                        ForEach(started) { book in AudiobookCard(book: book).frame(width: 140) }
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(BookFilter.allCases) { f in
                            Chip(title: L.t(f.labelKey), selected: f == request.filter) { request.filter = f }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                if failed {
                    StateView(kind: .failed) { Task { await load(request) } }
                } else if let books {
                    if books.isEmpty {
                        Text(L.t(request.query.isEmpty && request.filter == .all ? "books_empty_audio" : "books_no_results"))
                            .foregroundColor(Theme.textMuted).frame(maxWidth: .infinity).padding(32)
                    } else {
                        CoverGrid { ForEach(books) { AudiobookCard(book: $0) } }
                    }
                } else {
                    StateView(kind: .loading)
                }
            }
            .padding(.vertical, 12)
        }
        .screen()
        .navigationTitle(library.name ?? "")
        .searchable(text: $request.query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: L.t("books_search_audio"))
        .toolbar {
            Menu {
                Picker(L.t("books_sort"), selection: $request.sort) {
                    ForEach(BookSort.allCases) { Text(L.t($0.labelKey)).tag($0) }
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
            let new = try await app.api.audiobooks(library.id, query: r.query, filter: r.filter, sort: r.sort)
            guard r == request else { return }
            books = new
            let all = (try? await app.api.audiobooksContinue()) ?? []
            started = all.filter { ($0.libraryId ?? library.id) == library.id }
        } catch {
            if r == request, !Task.isCancelled { failed = true }
        }
    }
}

struct AudiobookCard: View {
    let book: Audiobook

    var body: some View {
        NavigationLink(value: Route.audiobook(book.id)) {
            VStack(alignment: .leading, spacing: 4) {
                CoverLabel(path: book.coverPath, icon: "headphones", title: book.title, line: book.author)
                if let progress = book.progress { ProgressLine(value: progress) }
                if book.finished == true { Text(L.t("books_filter_heard")).font(.caption).foregroundColor(Theme.gold) }
            }
        }
        .buttonStyle(.plain)
    }
}

/// Page of an audiobook: listen, go on, mark as heard, chapters.
struct AudiobookView: View {
    @EnvironmentObject private var app: AppModel
    let id: String
    @State private var finished: Bool?

    var body: some View {
        LoadedPage(load: { try await app.api.audiobook(id) }) { detail in
            let book = detail.book
            let heard = finished ?? book.finished ?? false
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    CoverHeader(path: book.coverPath, icon: "headphones", title: book.title ?? "", lines: [
                        book.author ?? "",
                        book.narrator.map { L.t("books_narrator") + ": " + $0 } ?? "",
                        [book.series, book.year.map(String.init), detail.duration > 0 ? clock(detail.duration) : nil].compactMap { $0 }.joined(separator: " · "),
                    ])
                    VStack(alignment: .leading, spacing: 12) {
                        if detail.files.isEmpty {
                            Text(L.t("books_no_files")).foregroundColor(Theme.textMuted)
                        } else {
                            actions(detail, heard)
                        }
                        if let progress = book.progress, !heard { ProgressLine(value: progress) }
                        if let text = book.description, !text.isEmpty { Text(text).foregroundColor(Theme.textBody) }
                    }
                    .padding(.horizontal, 16)
                    if !detail.chapters.isEmpty {
                        Text(L.t("books_chapters")).font(.title3.bold()).foregroundColor(Theme.textPrimary).padding(.horizontal, 16)
                        LazyVStack(spacing: 0) {
                            ForEach(Array(detail.chapters.enumerated()), id: \.offset) { n, chapter in
                                ChapterRow(number: n + 1, chapter: chapter, current: false) { listen(detail, at: chapter.startSeconds) }
                                    .padding(.horizontal, 16)
                            }
                        }
                    }
                }
                .padding(.vertical, 16)
            }
        }
    }

    @ViewBuilder
    private func actions(_ detail: AudiobookDetail, _ heard: Bool) -> some View {
        let resumes = detail.resumeAt > 0
        Button { listen(detail, at: nil) } label: {
            Label(L.t(resumes ? "books_continue_listening" : "books_listen"), systemImage: "headphones")
        }
        .buttonStyle(GoldButtonStyle())
        HStack(spacing: 10) {
            if resumes { Button(L.t("books_from_start")) { listen(detail, at: 0) }.buttonStyle(SoftButtonStyle()) }
            Button(L.t(heard ? "books_unmark_heard" : "books_mark_heard")) { mark(detail, !heard) }.buttonStyle(SoftButtonStyle())
        }
    }

    /// The book is asked for again: its place may be newer than this page.
    private func listen(_ detail: AudiobookDetail, at seconds: Double?) {
        if seconds == nil, app.book.isOpen(id) { return app.book.resume() }
        Task {
            let fresh = seconds == nil ? try? await app.api.audiobook(id) : nil
            app.book.play(fresh ?? detail, at: seconds)
        }
    }

    private func mark(_ detail: AudiobookDetail, _ heard: Bool) {
        Task {
            do {
                try await app.api.audiobookProgress(id, AudiobookProgress(positionSeconds: heard ? detail.book.positionSeconds ?? 0 : 0, finished: heard))
                finished = heard
            } catch {
                app.alert = L.t("music_action_failed")
            }
        }
    }
}

struct ChapterRow: View {
    let number: Int
    let chapter: BookChapter
    let current: Bool
    let play: () -> Void

    var body: some View {
        Button(action: play) {
            HStack {
                Text(chapter.title.flatMap { $0.isEmpty ? nil : $0 } ?? L.f("books_chapter_n", number))
                    .foregroundColor(current ? Theme.gold : Theme.textPrimary)
                    .multilineTextAlignment(.leading)
                Spacer()
                Text(clock(chapter.startSeconds)).font(.caption.monospacedDigit()).foregroundColor(Theme.textMuted)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
