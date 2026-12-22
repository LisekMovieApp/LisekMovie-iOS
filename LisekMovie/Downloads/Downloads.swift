import AVFoundation
import Network
import UIKit

/// Offline viewing: films and episodes saved on the phone with the server's own download
/// API, played without a connection, and the position sent back once the server can be
/// reached. The transfers belong to the system, which goes on while the app is closed.
@MainActor
final class Downloads: NSObject, ObservableObject {
    static let sessionName = "com.lisekmovie.ios.downloads"
    static let shared = Downloads()

    @Published private(set) var items: [Download] = []
    /// Bytes of running downloads, by id.
    @Published private(set) var arrived: [String: Int64] = [:]

    /// File extensions of titles seen in this run, by download id.
    @Published private(set) var formats: [String: String] = [:]

    /// Set by the app at start.
    weak var app: AppModel?
    /// Told when the system's events for a closed app are handled.
    var eventsHandled: (() -> Void)?

    let files: DownloadFiles
    private let listFile: URL
    private var connections: URLSession!
    /// Bytes of parts on the way, by task.
    private var onTheWay: [Int: (id: String, bytes: Int64)] = [:]
    private var tickets: [String: Int] = [:]
    private var working = false
    private var syncing = false
    private var lastShown = Date.distantPast
    private let network = NWPathMonitor()

    private override init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var root = support.appendingPathComponent("downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // Films can be fetched again: they do not belong in the phone's backup.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
        files = DownloadFiles(root: root)
        listFile = support.appendingPathComponent("downloads.json")
        super.init()
        items = (try? Data(contentsOf: listFile)).flatMap { try? JSONDecoder().decode([Download].self, from: $0) } ?? []
        files.keepOnly(Set(items.map(\.id)))
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionName)
        config.httpMaximumConnectionsPerHost = 2
        config.sessionSendsLaunchEvents = true
        connections = URLSession(configuration: config, delegate: self, delegateQueue: .main)
        network.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in self?.refresh() }
        }
        network.start(queue: .main)
    }

    func download(_ itemId: String) -> Download? {
        guard let server = app?.session?.server.id else { return nil }
        return items.first { $0.itemId == itemId && $0.serverId == server }
    }

    /// Finds out the format of a title's file, so its page can say beforehand that the phone
    /// would not open it. Only a download ticket names the file.
    func learnFormat(_ itemId: String) async {
        guard let app, let server = app.session?.server.id, formats[Download.key(server, itemId)] == nil else { return }
        guard let name = try? await app.api.downloadTicket(itemId).fileName else { return }
        formats[Download.key(server, itemId)] = Download.fileExtension(name)
    }

    /// The format ("MKV") when the phone cannot open this title's file; nil when it can or
    /// nobody knows yet.
    func closedFormat(_ itemId: String) -> String? {
        guard let server = app?.session?.server.id, let ext = formats[Download.key(server, itemId)] else { return nil }
        return Download.opens("." + ext) ? nil : ext.uppercased()
    }

    func fraction(_ d: Download) -> Double {
        d.sizeBytes > 0 ? min(Double(arrived[d.id] ?? 0) / Double(d.sizeBytes), 1) : 0
    }

    /// Asks the server for the file and adds it to the list. Throws a message for the user.
    func add(_ download: Download) async throws {
        guard let app, !items.contains(where: { $0.id == download.id && $0.status != .failed }) else { return }
        var new = download
        do {
            let ticket = try await app.api.downloadTicket(download.itemId)
            new.fileName = ticket.fileName ?? ""
            new.sizeBytes = ticket.sizeBytes ?? 0
            formats[new.id] = Download.fileExtension(new.fileName)
        } catch let e as ApiError {
            throw UserMessage(Self.reason(e.code) ?? e.userMessage)
        }
        guard Download.opens(new.fileName) else {
            throw UserMessage(L.f("download_format", Download.fileExtension(new.fileName).uppercased()))
        }
        guard new.sizeBytes < freeBytes else { throw UserMessage(L.t("download_no_space")) }
        remove(new.id)
        items.append(new)
        save()
        refresh()
    }

    static func reason(_ code: String?, _ fileName: String = "") -> String? {
        switch code {
        case "downloads_disabled"?: return L.t("download_not_allowed")
        case "media_file_unavailable"?: return L.t("error_file_unavailable")
        case "format"?: return L.f("download_format", Download.fileExtension(fileName).uppercased())
        default: return nil
        }
    }

    func retry(_ d: Download) {
        tickets[d.id] = nil
        update(d.id) { $0.status = .queued; $0.error = nil }
        refresh()
    }

    /// Stops a download and deletes its files.
    func remove(_ id: String) {
        cancel(id)
        items.removeAll { $0.id == id }
        arrived[id] = nil
        files.remove(id)
        save()
        refresh()
    }

    func removeServer(_ serverId: String) {
        for d in items where d.serverId == serverId { remove(d.id) }
    }

    var freeBytes: Int64 {
        let values = try? files.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? .max
    }

    var usedBytes: Int64 { items.reduce(0) { $0 + ($1.status == .done ? $1.sizeBytes : arrived[$1.id] ?? 0) } }

    private func update(_ id: String, _ change: (inout Download) -> Void) {
        guard let n = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[n])
        save()
    }

    private func save() {
        try? JSONEncoder().encode(items).write(to: listFile, options: .atomic)
    }

    // MARK: Transfers

    /// Goes on with what can go on: called when the app opens, a session starts, the
    /// network is back and a download ends.
    func refresh() {
        guard !working, let app, let server = app.session?.server.id else { return }
        working = true
        Task {
            await next(server, app.api)
            working = false
            await sync()
        }
    }

    /// Starts the oldest unfinished download, unless its transfers still run.
    private func next(_ server: String, _ api: ApiClient) async {
        let tasks = await connections.allTasks
        for d in items.sorted(by: { $0.addedAt < $1.addedAt }) where d.serverId == server && d.status != .done && d.status != .failed {
            let parts = DownloadParts(total: d.sizeBytes)
            arrived[d.id] = files.arrived(d.id, parts)
            let running = Set(tasks.filter { $0.state == .running || $0.state == .suspended }.compactMap { Self.part($0) }.filter { $0.id == d.id }.map(\.n))
            let missing = files.missing(d.id, parts).filter { !running.contains($0) }
            if missing.isEmpty, running.isEmpty {
                await finish(d, parts, api)
                continue
            }
            if missing.isEmpty { return }
            do {
                let ticket = try await api.downloadTicket(d.itemId)
                guard ticket.sizeBytes == d.sizeBytes, let url = api.absolute(ticket.url) else {
                    // Another file by now: its parts do not fit these.
                    cancel(d.id)
                    files.remove(d.id)
                    arrived[d.id] = nil
                    update(d.id) {
                        $0.sizeBytes = ticket.sizeBytes ?? 0
                        $0.fileName = ticket.fileName ?? $0.fileName
                        $0.status = $0.sizeBytes > 0 ? .queued : .failed
                    }
                    continue
                }
                for n in missing {
                    var request = URLRequest(url: url)
                    request.setValue(parts.header(n), forHTTPHeaderField: "Range")
                    let task = connections.downloadTask(with: request)
                    task.taskDescription = "\(d.id)/\(n)"
                    task.countOfBytesClientExpectsToReceive = parts.length(n)
                    task.resume()
                }
                update(d.id) { $0.status = .running; $0.error = nil }
            } catch let e as ApiError {
                refused(d.id, e.status, e.code)
            } catch {
                refused(d.id, 0, nil)
            }
            return
        }
    }

    private func refused(_ id: String, _ status: Int, _ code: String?) {
        cancel(id)
        let later = status == 0 || status == 401 || status == 429 || status >= 500
        update(id) {
            $0.status = later ? .waiting : .failed
            $0.error = later ? nil : code
        }
        // The server may only be restarting.
        if later {
            Task {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                refresh()
            }
        }
    }

    private func cancel(_ id: String) {
        onTheWay = onTheWay.filter { $0.value.id != id }
        connections.getAllTasks { tasks in
            for task in tasks where Self.part(task)?.id == id { task.cancel() }
        }
    }

    /// All parts are here: one file, its poster and the place to start from.
    private func finish(_ d: Download, _ parts: DownloadParts, _ api: ApiClient) async {
        let files = self.files
        do {
            let whole = try await Task.detached {
                guard try files.join(d.id, parts) else { return false }
                try files.finish(d)
                return true
            }.value
            guard whole else { return refused(d.id, 0, nil) }
        } catch {
            return update(d.id) { $0.status = .failed }
        }
        guard items.contains(where: { $0.id == d.id }) else { return files.remove(d.id) }
        guard (try? await AVURLAsset(url: files.video(d)).load(.isPlayable)) == true else {
            files.remove(d.id)
            return update(d.id) { $0.status = .failed; $0.error = "format" }
        }
        if let url = api.absolute(d.imagePath), let picture = await api.picture(url) {
            try? picture.write(to: files.poster(d))
        }
        let state = try? await api.watchState(of: d.itemId)
        update(d.id) {
            $0.status = .done
            if let state, !$0.pendingSync {
                $0.positionSeconds = state.positionSeconds ?? 0
                $0.durationSeconds = state.durationSeconds
            }
        }
        arrived[d.id] = nil
    }

    /// The download and part a transfer belongs to.
    nonisolated static func part(_ task: URLSessionTask) -> (id: String, n: Int)? {
        guard let text = task.taskDescription, let slash = text.lastIndex(of: "/"),
              let n = Int(text[text.index(after: slash)...]) else { return nil }
        return (String(text[..<slash]), n)
    }

    // MARK: Watched offline

    /// The offline player's place; sent to the server later.
    func savePosition(_ id: String, _ position: Double, length: Double, ended: Bool) {
        update(id) {
            $0.positionSeconds = ended ? 0 : position
            if length > 0 { $0.durationSeconds = length }
            $0.watched = ended
            $0.pendingSync = true
        }
    }

    /// Sends the places watched offline: a playback started there and stopped at once (the
    /// server keeps it as the resume point), or "watched". Then takes newer ones from the server.
    func sync() async {
        guard !syncing, let app, let server = app.session?.server.id else { return }
        syncing = true
        defer { syncing = false }
        for d in items where d.pendingSync && d.serverId == server {
            do {
                if d.watched {
                    try await app.api.setState(d.itemId, FlagsRequest(watched: true))
                } else {
                    let start = StartRequest(client: Capabilities.detect(), startPositionSeconds: d.positionSeconds)
                    let session = try await app.api.startPlayback(d.itemId, start)
                    _ = try await app.api.reportProgress(PlaybackProgress(
                        sessionId: session.sessionId,
                        positionSeconds: d.positionSeconds,
                        durationSeconds: d.durationSeconds ?? session.durationSeconds ?? 0,
                        paused: true,
                        event: "stop"
                    ))
                }
            } catch let e as ApiError where e.status == 404 || e.status == 403 {
                // Gone from the server: nothing to send.
            } catch {
                return
            }
            // Not when it was watched further meanwhile.
            update(d.id) { if $0.positionSeconds == d.positionSeconds && $0.watched == d.watched { $0.pendingSync = false } }
        }
        guard items.contains(where: { $0.serverId == server && $0.status == .done }), let list = try? await app.api.watchList() else { return }
        let states = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for d in items where d.serverId == server && !d.pendingSync {
            guard let state = states[d.itemId] else { continue }
            let (position, watched) = (state.positionSeconds ?? 0, state.watched ?? false)
            if d.positionSeconds != position || d.watched != watched {
                update(d.id) { if !$0.pendingSync { $0.positionSeconds = position; $0.watched = watched } }
            }
        }
    }
}

extension Downloads: URLSessionDownloadDelegate {
    // The session's delegate queue is the main queue.

    nonisolated func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        MainActor.assumeIsolated {
            guard let (id, n) = Self.part(downloadTask), let d = items.first(where: { $0.id == id }) else { return }
            let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
            let parts = DownloadParts(total: d.sizeBytes)
            guard status == 206 || (status == 200 && parts.count == 1), n < parts.count, files.length(location) == parts.length(n) else { return }
            let place = files.part(id, n)
            try? FileManager.default.createDirectory(at: files.folder(id), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: place)
            // Here and now: the system deletes the file when this returns.
            try? FileManager.default.moveItem(at: location, to: place)
        }
    }

    nonisolated func urlSession(
        _ s: URLSession, downloadTask: URLSessionDownloadTask,
        didWriteData: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        MainActor.assumeIsolated {
            guard let (id, _) = Self.part(downloadTask), let d = items.first(where: { $0.id == id }) else { return }
            onTheWay[downloadTask.taskIdentifier] = (id, totalBytesWritten)
            guard Date().timeIntervalSince(lastShown) > 1 else { return }
            lastShown = Date()
            let moving = onTheWay.values.filter { $0.id == id }.reduce(0) { $0 + $1.bytes }
            arrived[id] = files.arrived(id, DownloadParts(total: d.sizeBytes)) + moving
        }
    }

    nonisolated func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        MainActor.assumeIsolated {
            onTheWay[task.taskIdentifier] = nil
            guard let (id, n) = Self.part(task), let d = items.first(where: { $0.id == id }) else { return }
            if (error as? URLError)?.code == .cancelled { return }
            let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
            let parts = DownloadParts(total: d.sizeBytes)
            if error == nil, files.length(files.part(id, n)) == parts.length(n) {
                if files.missing(id, parts).isEmpty { refresh() }
                return
            }
            // The server was restarted and forgot the address: a new one, a few times.
            if error == nil, status == 401, tickets[id, default: 0] < 3 {
                tickets[id, default: 0] += 1
                cancel(id)
                update(id) { $0.status = .queued }
                refresh()
                return
            }
            refused(id, error == nil ? status : 0, status == 403 ? "downloads_disabled" : nil)
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        MainActor.assumeIsolated {
            eventsHandled?()
            eventsHandled = nil
        }
    }
}
