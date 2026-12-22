import Foundation

/// Where one download is.
enum DownloadStatus: String, Codable {
    /// Waiting for its turn, or for its server to be signed in.
    case queued
    case running
    /// Stopped by a lost connection; goes on by itself.
    case waiting
    /// The server refused it, or this phone cannot play the file.
    case failed
    case done
}

/// A film or episode saved on this phone (the server's original file), with the viewer's
/// place in it.
struct Download: Codable, Identifiable, Equatable {
    var itemId: String
    /// `ServerEntry.id` of the server it came from: progress goes back only there.
    var serverId: String
    var title: String
    var seriesTitle: String?
    var season: Int?
    var episode: Int?
    /// Server path of the poster saved with it.
    var imagePath: String?
    var fileName = ""
    var sizeBytes: Int64 = 0
    var status = DownloadStatus.queued
    /// Server error code of a failed download, or `format`.
    var error: String?
    var positionSeconds: Double = 0
    var durationSeconds: Double?
    var watched = false
    /// Watched offline: the position still has to go to the server.
    var pendingSync = false
    var addedAt = Date()

    var id: String { Self.key(serverId, itemId) }

    static func key(_ serverId: String, _ itemId: String) -> String { DownloadFiles.safe(serverId) + "/" + DownloadFiles.safe(itemId) }

    /// "S1E2 · Title" of an episode, else the title.
    var line: String {
        guard season != nil || episode != nil else { return title }
        return "S\(season ?? 0)E\(episode ?? 0)" + (title.isEmpty ? "" : " · " + title)
    }

    /// Watched share; nil when not started or finished.
    var watchProgress: Double? {
        guard let d = durationSeconds, d > 0, !watched, positionSeconds > 0 else { return nil }
        return min(positionSeconds / d, 1)
    }

    /// iOS opens MP4 and MOV files; MKV and others only play through the server.
    static func opens(_ fileName: String) -> Bool { ["mp4", "m4v", "mov"].contains(fileExtension(fileName)) }

    /// The file's extension, `mp4` when it has none that is safe to use.
    static func fileExtension(_ fileName: String) -> String {
        guard let dot = fileName.lastIndex(of: ".") else { return "" }
        return String(fileName[fileName.index(after: dot)...].lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(8))
    }

    /// "1.4 GB", "700 MB" (as the web panel shows download sizes).
    static func sizeText(_ bytes: Int64) -> String {
        var value = Double(max(bytes, 0))
        var unit = 0
        let units = ["B", "KB", "MB", "GB", "TB"]
        while value >= 1024, unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        return (value >= 10 || unit == 0 ? String(format: "%.0f ", value) : String(format: "%.1f ", value)) + units[unit]
    }
}

/// A file is fetched in parts, each a request of its own (HTTP Range): what arrived stays
/// after a lost connection, and the system goes on while the app is closed.
struct DownloadParts: Equatable {
    static let size: Int64 = 64 * 1024 * 1024
    var total: Int64
    var size = DownloadParts.size

    var count: Int { total <= 0 ? 0 : Int((total + size - 1) / size) }

    /// First and last byte of part `n`.
    func range(_ n: Int) -> ClosedRange<Int64> {
        let start = Int64(n) * size
        return start...min(start + size, total) - 1
    }

    func length(_ n: Int) -> Int64 { Int64(range(n).count) }
    func header(_ n: Int) -> String { "bytes=\(range(n).lowerBound)-\(range(n).upperBound)" }
}

/// The files of the downloads: one folder for each.
struct DownloadFiles {
    var root: URL
    private var manager: FileManager { .default }

    /// A name that stays inside its folder.
    static func safe(_ value: String) -> String {
        let kept = value.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == ".") }
        let name = kept.replacingOccurrences(of: "..", with: "_")
        return name.isEmpty || name == "." ? "_" : name
    }

    func folder(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }
    func video(_ d: Download) -> URL {
        let ext = Download.fileExtension(d.fileName)
        return folder(d.id).appendingPathComponent("video." + (ext.isEmpty ? "mp4" : ext))
    }
    func poster(_ d: Download) -> URL { folder(d.id).appendingPathComponent("poster.jpg") }
    private func joined(_ id: String) -> URL { folder(id).appendingPathComponent("video.joined") }
    func part(_ id: String, _ n: Int) -> URL { folder(id).appendingPathComponent("part.\(n)") }

    func length(_ url: URL) -> Int64 {
        ((try? manager.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// The parts still to fetch: those neither joined nor waiting to be joined.
    func missing(_ id: String, _ parts: DownloadParts) -> [Int] {
        let done = Int(length(joined(id)) / parts.size)
        if length(joined(id)) >= parts.total { return [] }
        return (done..<max(done, parts.count)).filter { length(part(id, $0)) != parts.length($0) }
    }

    /// Bytes that have arrived.
    func arrived(_ id: String, _ parts: DownloadParts) -> Int64 {
        let gone = Set(missing(id, parts))
        return (0..<parts.count).reduce(0) { $0 + (gone.contains($1) ? 0 : parts.length($1)) }
    }

    /// Adds the parts that follow the joined file to it. True once the file is whole.
    func join(_ id: String, _ parts: DownloadParts) throws -> Bool {
        let whole = joined(id)
        if !manager.fileExists(atPath: whole.path) { manager.createFile(atPath: whole.path, contents: nil) }
        if length(whole) < parts.total {
            // A join cut off in the middle of a part is done again from that part's start.
            var next = Int(length(whole) / parts.size)
            let out = try FileHandle(forWritingTo: whole)
            defer { try? out.close() }
            try out.truncate(atOffset: UInt64(Int64(next) * parts.size))
            while next < parts.count, length(part(id, next)) == parts.length(next) {
                try out.seekToEnd()
                let from = try FileHandle(forReadingFrom: part(id, next))
                defer { try? from.close() }
                while let data = try from.read(upToCount: 1 << 20), !data.isEmpty { try out.write(contentsOf: data) }
                try? manager.removeItem(at: part(id, next))
                next += 1
            }
        }
        return length(whole) == parts.total
    }

    /// The joined file becomes the video.
    func finish(_ d: Download) throws {
        try? manager.removeItem(at: video(d))
        try manager.moveItem(at: joined(d.id), to: video(d))
    }

    func remove(_ id: String) { try? manager.removeItem(at: folder(id)) }

    /// Removes folders that belong to no download.
    func keepOnly(_ ids: Set<String>) {
        for server in (try? manager.contentsOfDirectory(atPath: root.path)) ?? [] {
            for item in (try? manager.contentsOfDirectory(atPath: root.appendingPathComponent(server).path)) ?? []
            where !ids.contains(server + "/" + item) { remove(server + "/" + item) }
        }
    }
}
