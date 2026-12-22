import Foundation

// E-books and comics (`/api/ebooks/*`).

struct Ebook: Decodable, Identifiable, Hashable {
    var id: String
    var libraryId: String?
    var title: String?
    var author: String?
    var series: String?
    var year: Int?
    var description: String?
    var hasCover: Bool?
    /// Read share of the book.
    var fraction: Double?
    var finished: Bool?
    var rightToLeft: Bool?
    var defaultFileId: String?

    var coverPath: String? { hasCover == true ? "/api/ebooks/books/\(id)/cover" : nil }
    var progress: Double? { finished != true && (fraction ?? 0) > 0 ? min(fraction ?? 0, 1) : nil }
}

/// One format of a book and how this app opens it.
struct EbookFile: Decodable, Identifiable, Hashable {
    enum Reader { case epub, pdf, comic, html, text, converted }

    var id: String
    var format: String?
    var fileSize: Int64?
    var pageCount: Int?
    var name: String?
    /// `epub`, `pdf`, `comic`, `html`, `text`, `convert` or `download`.
    var reader: String?
    /// For `convert`: the server can make an EPUB of it (or a PDF of DJVU).
    var convertible: Bool?

    /// Nil: this app cannot show it.
    var opens: Reader? {
        switch reader {
        case "epub"?: return .epub
        case "pdf"?: return .pdf
        case "comic"?: return .comic
        case "html"?: return .html
        case "text"?: return .text
        case "convert"?: return convertible == true ? .converted : nil
        default: return nil
        }
    }

    var contentPath: String { "/api/ebooks/files/\(id)/content" }
    var convertedPath: String { "/api/ebooks/files/\(id)/epub" }
    func pagePath(_ page: Int) -> String { "/api/ebooks/files/\(id)/page/\(page)" }
}

struct EbookProgress: Decodable, Hashable {
    var fileId: String?
    var locator: String?
    var fraction: Double?
    var finished: Bool?
}

/// A bookmark, highlight or note.
struct EbookAnnotation: Decodable, Identifiable, Hashable {
    var id: String
    var kind: String?
    var locator: String?
    var quote: String?
    var note: String?
}

struct EbookDetail: Decodable {
    var book: Ebook
    var files: [EbookFile]?
    var progress: EbookProgress?
    var annotations: [EbookAnnotation]?

    /// The file to open: the last one read, the chosen one, else the first this app shows.
    var preferredFile: EbookFile? {
        let shown = (files ?? []).filter { $0.opens != nil }
        return shown.first { $0.id == progress?.fileId } ?? shown.first { $0.id == book.defaultFileId } ?? shown.first
    }
}

struct EbookProgressRequest: Encodable {
    var fileId: String?
    var locator: String
    var fraction: Double
    var finished: Bool?
}

struct AnnotationRequest: Encodable {
    var kind = "bookmark"
    var locator: String
    var note: String?
}

struct ComicInfo: Decodable {
    var pages: Int?
    var rightToLeft: Bool?
}

enum EbookFilter: String, CaseIterable, Identifiable {
    case all, inProgress = "in_progress", unread, finished
    var id: String { rawValue }

    var labelKey: String {
        switch self {
        case .all: return "books_filter_all"
        case .inProgress: return "books_filter_in_progress"
        case .unread: return "ebooks_filter_unread"
        case .finished: return "ebooks_filter_read"
        }
    }
}

enum EbookSort: String, CaseIterable, Identifiable {
    case title, author, series, recent, read
    var id: String { rawValue }
    var labelKey: String { self == .read ? "ebooks_sort_read" : "books_sort_" + rawValue }
}

extension ApiClient {
    func ebooks(_ library: String, query: String, filter: EbookFilter, sort: EbookSort) async throws -> [Ebook] {
        var path = "api/ebooks/\(seg(library))/books?sort=\(sort.rawValue)"
        if filter != .all { path += "&filter=\(filter.rawValue)" }
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { path += "&q=\(seg(q))" }
        return try await get(path)
    }

    func ebook(_ id: String) async throws -> EbookDetail { try await get("api/ebooks/books/\(seg(id))") }
    func ebooksContinue() async throws -> [Ebook] { try await get("api/ebooks/continue") }
    func comic(_ file: String) async throws -> ComicInfo { try await get("api/ebooks/files/\(seg(file))/pages") }

    func ebookProgress(_ book: String, _ progress: EbookProgressRequest) async throws {
        _ = try await send("PUT", "api/ebooks/books/\(seg(book))/progress", body: encode(progress))
    }

    func annotate(_ book: String, _ annotation: AnnotationRequest) async throws -> EbookAnnotation {
        try decode(try await send("POST", "api/ebooks/books/\(seg(book))/annotations", body: encode(annotation)))
    }

    func deleteAnnotation(_ id: String) async throws { _ = try await send("DELETE", "api/ebooks/annotations/\(seg(id))") }

    /// A book file as it is. The server may take a while to convert one.
    func bookFile(_ path: String) async throws -> Data { try await send("GET", path, timeout: 180) }
}
