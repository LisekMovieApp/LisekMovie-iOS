import Foundation

// Audiobooks (`/api/audiobooks/*`; LisekMovie-Desktop crates/lisek-core/src/books.rs).
// Positions are in book time: a file's `offsetSeconds` plus the time in that file.

struct Audiobook: Decodable, Identifiable, Hashable {
    var id: String
    var libraryId: String?
    var title: String?
    var author: String?
    var narrator: String?
    var series: String?
    var seriesIndex: Double?
    var year: Int?
    var description: String?
    var durationSeconds: Double?
    var hasCover: Bool?
    /// The listener's place in the whole book.
    var positionSeconds: Double?
    var speed: Double?
    var finished: Bool?

    var coverPath: String? { hasCover == true ? "/api/audiobooks/books/\(id)/cover" : nil }

    /// Listened share; nil when not started or finished.
    var progress: Double? {
        guard finished != true, let p = positionSeconds, p > 0, let d = durationSeconds, d > 0 else { return nil }
        return min(p / d, 1)
    }
}

/// One audio file of a book; files play one after another.
struct AudiobookFile: Decodable, Identifiable, Hashable {
    var id: String
    /// Where the file starts in the whole book.
    var offsetSeconds: Double?
    var durationSeconds: Double?
    /// False: the server converts the stream.
    var native: Bool?

    var start: Double { offsetSeconds ?? 0 }
    var length: Double { max(durationSeconds ?? 0, 0) }
    var streamPath: String { "/api/audiobooks/files/\(id)/stream" }
}

struct BookChapter: Decodable, Hashable {
    var title: String?
    var startSeconds: Double
}

struct Bookmark: Decodable, Identifiable, Hashable {
    var id: String
    var positionSeconds: Double
    var note: String?
}

struct AudiobookDetail: Decodable {
    var book: Audiobook
    var files: [AudiobookFile]
    var chapters: [BookChapter]
    var bookmarks: [Bookmark]

    /// Length of the whole book: the book's own figure, or the files'.
    var duration: Double {
        if let d = book.durationSeconds, d > 0 { return d }
        return files.last.map { $0.start + $0.length } ?? 0
    }

    /// The file playing at `seconds` of the book, and the time in it.
    func locate(_ seconds: Double) -> (file: Int, inside: Double)? {
        guard !files.isEmpty else { return nil }
        let s = max(seconds, 0)
        let n = files.lastIndex { $0.start <= s + 0.001 } ?? 0
        // Past the end of the last file: its end.
        return (n, min(max(s - files[n].start, 0), files[n].length))
    }

    /// The chapter at `seconds` of the book.
    func chapter(at seconds: Double) -> Int? { chapters.lastIndex { $0.startSeconds <= seconds + 0.5 } }

    /// Where the chapter at `seconds` ends.
    func chapterEnd(at seconds: Double) -> Double {
        chapters.first { $0.startSeconds > seconds + 0.5 }?.startSeconds ?? duration
    }

    /// The chapter's start, or the one before when near its start (like other players).
    func previousChapter(from now: Double) -> Double {
        guard let n = chapter(at: now) else { return 0 }
        return now - chapters[n].startSeconds > 3 || n == 0 ? chapters[n].startSeconds : chapters[n - 1].startSeconds
    }

    /// Where listening resumes: the saved place, or the start when finished or at the very end.
    var resumeAt: Double {
        let position = book.positionSeconds ?? 0
        return book.finished == true || position >= duration - 5 ? 0 : max(position, 0)
    }

    private enum Key: CodingKey { case book, files, chapters, bookmarks }

    init(book: Audiobook, files: [AudiobookFile] = [], chapters: [BookChapter] = [], bookmarks: [Bookmark] = []) {
        self.book = book
        self.files = files
        self.chapters = chapters
        self.bookmarks = bookmarks
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        book = try c.decode(Audiobook.self, forKey: .book)
        files = try c.decodeIfPresent([AudiobookFile].self, forKey: .files) ?? []
        chapters = try c.decodeIfPresent([BookChapter].self, forKey: .chapters) ?? []
        bookmarks = try c.decodeIfPresent([Bookmark].self, forKey: .bookmarks) ?? []
    }
}

/// `PUT /api/audiobooks/books/{id}/progress`; nil fields are left out.
struct AudiobookProgress: Encodable {
    var positionSeconds: Double
    var finished: Bool?
    var speed: Double?
}

struct BookmarkRequest: Encodable {
    var positionSeconds: Double
    var note: String?
}

enum BookSpeed {
    /// What the server keeps.
    static let range = 0.5...3.0
    static let choices = [0.75, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5]

    /// "1×", "1.25×".
    static func label(_ speed: Double) -> String {
        var text = String(format: "%.2f", speed)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text + "×"
    }
}

enum BookFilter: String, CaseIterable, Identifiable {
    case all, inProgress = "in_progress", unheard, finished
    var id: String { rawValue }

    var labelKey: String {
        switch self {
        case .all: return "books_filter_all"
        case .inProgress: return "books_filter_in_progress"
        case .unheard: return "books_filter_unheard"
        case .finished: return "books_filter_heard"
        }
    }
}

enum BookSort: String, CaseIterable, Identifiable {
    case title, author, series, recent, listened
    var id: String { rawValue }
    var labelKey: String { "books_sort_" + rawValue }
}

extension ApiClient {
    func audiobooks(_ library: String, query: String, filter: BookFilter, sort: BookSort) async throws -> [Audiobook] {
        var path = "api/audiobooks/\(seg(library))/books?sort=\(sort.rawValue)"
        if filter != .all { path += "&filter=\(filter.rawValue)" }
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { path += "&q=\(seg(q))" }
        return try await get(path)
    }

    func audiobook(_ id: String) async throws -> AudiobookDetail { try await get("api/audiobooks/books/\(seg(id))") }

    /// Books the listener has started.
    func audiobooksContinue() async throws -> [Audiobook] { try await get("api/audiobooks/continue") }

    func audiobookProgress(_ id: String, _ progress: AudiobookProgress) async throws {
        _ = try await send("PUT", "api/audiobooks/books/\(seg(id))/progress", body: encode(progress))
    }

    func addBookmark(_ book: String, at position: Double) async throws -> Bookmark {
        try decode(try await send("POST", "api/audiobooks/books/\(seg(book))/bookmarks", body: encode(BookmarkRequest(positionSeconds: position))))
    }

    func deleteBookmark(_ id: String) async throws { _ = try await send("DELETE", "api/audiobooks/bookmarks/\(seg(id))") }
}
