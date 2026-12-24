import Foundation

/// `GET /api/media/{id}/file-status` (server feature `file_status`): whether the file is gone
/// from the server's disk or was replaced lately.
struct FileStatus: Decodable {
    static let feature = "file_status"

    /// `missing`, or nil when the file is fine.
    var state: String?
    /// Set for some days after the file was replaced (ISO 8601).
    var reuploadedAt: String?
    var reuploadChange: ReuploadChange?

    /// The server cannot find the file: it cannot be played.
    var isMissing: Bool { state == "missing" }

    var mark: FileMark? { isMissing ? .missing : reuploadedAt == nil ? nil : .reuploaded }

    /// The day the file was replaced.
    var reuploadDay: Date? {
        guard let text = reuploadedAt else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return format.date(from: String(text.prefix(19)))
    }
}

/// What the replaced file was like, and what the new one is like.
struct ReuploadChange: Decodable {
    var before: FileFacts?
    var after: FileFacts?

    /// The facts known on both sides that differ. Lengths within a second of each other
    /// count as equal.
    var differences: [FileDifference] {
        guard let b = before, let a = after else { return [] }
        var found: [FileDifference] = []
        if let (old, new) = Self.pair(b.height, a.height) { found.append(.height(old, new)) }
        if let (old, new) = Self.pair(b.size, a.size) { found.append(.size(old, new)) }
        if let old = b.videoCodec, let new = a.videoCodec, !old.isEmpty, !new.isEmpty,
           old.caseInsensitiveCompare(new) != .orderedSame { found.append(.codec(old, new)) }
        if let old = b.duration, let new = a.duration, old > 0, new > 0, abs(old - new) >= 1 { found.append(.length(old, new)) }
        return found
    }

    private static func pair(_ old: Int64?, _ new: Int64?) -> (Int64, Int64)? {
        guard let old, let new, old > 0, new > 0, old != new else { return nil }
        return (old, new)
    }
}

/// Facts about a video file; each may be unknown.
struct FileFacts: Decodable {
    var height: Int64?
    /// Bytes.
    var size: Int64?
    var videoCodec: String?
    /// Seconds.
    var duration: Double?
}

/// A fact that differs between the old and the new file.
enum FileDifference: Equatable {
    case height(Int64, Int64)
    case size(Int64, Int64)
    case codec(String, String)
    case length(Double, Double)
}

/// `GET /api/media/file-flags`: the marks of the whole library at once.
struct FileFlags: Decodable {
    struct Reuploaded: Decodable {
        var id: String?
        /// The series card an episode shows under.
        var seriesItemId: String?
    }

    var reuploaded: [Reuploaded]?
    var missing: [String]?
}

/// The mark a card shows.
enum FileMark { case missing, reuploaded }

/// `FileFlags` ready to look items up in.
struct FileMarks: Equatable {
    private var missing: Set<String> = []
    private var reuploaded: Set<String> = []

    init(_ flags: FileFlags = FileFlags()) {
        missing = Set(flags.missing ?? [])
        // A series card stands for its episodes.
        reuploaded = Set((flags.reuploaded ?? []).flatMap { [$0.id, $0.seriesItemId].compactMap { $0 } })
    }

    /// A missing file wins over a replaced one.
    func of(_ id: String) -> FileMark? {
        missing.contains(id) ? .missing : reuploaded.contains(id) ? .reuploaded : nil
    }
}

extension ApiClient {
    /// Nil on servers without the feature.
    func fileStatus(_ id: String) async throws -> FileStatus? {
        guard await has(FileStatus.feature) else { return nil }
        let status: FileStatus = try await get("api/media/\(seg(id))/file-status")
        return status
    }

    /// The file marks of every card. Asked at most every five minutes.
    func fileFlags() async throws -> FileFlags {
        guard await has(FileStatus.feature) else { return FileFlags() }
        return try await get("api/media/file-flags")
    }
}
