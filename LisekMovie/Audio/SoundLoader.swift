import AVFoundation
import UniformTypeIdentifiers

/// Where a sound comes from.
struct SoundSource {
    var url: URL
    /// Not nil: the server converts the file while it is read (MP3, always `Self.bytesPerSecond`),
    /// and says neither its length nor its place; this is how long it plays.
    var convertedSeconds: Double?

    /// The server converts to 256 kbit/s.
    static let bytesPerSecond: Double = 32_000
}

/// Feeds AVPlayer from the server through the app's own signed-in requests: the player
/// cannot send the session header by itself, and a long book outlives its token.
final class SoundLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    private static let scheme = "lisekmovie-sound"
    private static let chunk: Int64 = 1 << 20

    private let api: ApiClient
    private let source: SoundSource
    private let queue = DispatchQueue(label: "lisekmovie.sound")
    // Used only on `queue`.
    private var running: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var converted: ConvertedStream?
    /// The item to play.
    private(set) lazy var asset: AVURLAsset = {
        let made = AVURLAsset(url: URL(string: Self.scheme + "://" + UUID().uuidString)!)
        made.resourceLoader.setDelegate(self, queue: queue)
        return made
    }()

    init(_ api: ApiClient, _ source: SoundSource) {
        self.api = api
        self.source = source
    }

    /// Stops all requests; the item cannot be played afterwards.
    func close() {
        queue.async { [self] in
            running.values.forEach { $0.cancel() }
            running = [:]
            converted?.close()
            converted = nil
        }
    }

    /// Seconds of a converted stream that are here already; nil for others.
    func converted(_ answer: @escaping @Sendable (Double) -> Void) {
        queue.async { [self] in answer(Double(converted?.arrived ?? 0) / SoundSource.bytesPerSecond) }
    }

    func resourceLoader(_ loader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        let stream: ConvertedStream?
        if let seconds = source.convertedSeconds {
            let existing = converted ?? ConvertedStream(length: max(Int64(seconds * SoundSource.bytesPerSecond), 1)) { [api, source] in
                try await api.stream(source.url)
            }
            converted = existing
            stream = existing
        } else {
            stream = nil
        }
        let key = ObjectIdentifier(request)
        running[key] = Task { [weak self, api, source] in
            do {
                if let stream {
                    try await Self.answer(request, stream)
                } else {
                    try await Self.answer(request, api, source.url)
                }
                if !Task.isCancelled { request.finishLoading() }
            } catch {
                if !Task.isCancelled { request.finishLoading(with: error) }
            }
            self?.queue.async { self?.running[key] = nil }
        }
        return true
    }

    func resourceLoader(_ loader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        running.removeValue(forKey: ObjectIdentifier(request))?.cancel()
    }

    /// A file as it is: the parts the player asks for.
    private static func answer(_ request: AVAssetResourceLoadingRequest, _ api: ApiClient, _ url: URL) async throws {
        if let info = request.contentInformationRequest {
            let (_, response) = try await api.part(url, 0...1)
            info.contentType = response.mimeType.flatMap { UTType(mimeType: $0)?.identifier } ?? UTType.audio.identifier
            info.contentLength = total(response)
            info.isByteRangeAccessSupported = response.statusCode == 206
        }
        guard let data = request.dataRequest else { return }
        var at = data.currentOffset
        let end = data.requestsAllDataToEndOfResource ? Int64.max : data.requestedOffset + Int64(data.requestedLength)
        // Short first, so it starts soon.
        var size: Int64 = 128 * 1024
        while at < end {
            try Task.checkCancellation()
            let (bytes, response) = try await api.part(url, at...min(at + size, end) - 1)
            try Task.checkCancellation()
            // An older server may send all of it.
            data.respond(with: response.statusCode == 206 ? bytes : bytes.dropFirst(Int(at)))
            at += Int64(bytes.count)
            size = chunk
            if bytes.isEmpty || at >= total(response) { return }
        }
    }

    /// Length of the whole file behind a part of it.
    private static func total(_ response: HTTPURLResponse) -> Int64 {
        let range = response.value(forHTTPHeaderField: "Content-Range")
        return range?.split(separator: "/").last.flatMap { Int64($0) } ?? max(response.expectedContentLength, 0)
    }

    private static func answer(_ request: AVAssetResourceLoadingRequest, _ stream: ConvertedStream) async throws {
        if let info = request.contentInformationRequest {
            info.contentType = UTType.mp3.identifier
            info.contentLength = stream.length
            info.isByteRangeAccessSupported = true
        }
        guard let data = request.dataRequest else { return }
        var at = data.currentOffset
        let end = data.requestsAllDataToEndOfResource ? stream.length : min(data.requestedOffset + Int64(data.requestedLength), stream.length)
        while at < end {
            try Task.checkCancellation()
            let bytes = try await stream.read(at, Int(min(end - at, chunk)))
            try Task.checkCancellation()
            data.respond(with: bytes)
            at += Int64(bytes.count)
        }
    }
}

/// A stream the server converts, kept in a temporary file as it arrives, so the player can
/// go back in it. Its length is worked out from its duration; what the stream lacks to it
/// at the end is silence.
final class ConvertedStream: @unchecked Sendable {
    let length: Int64
    private let file: URL
    private let lock = NSLock()
    private var here: Int64 = 0
    private var ended = false
    private var failure: Error?
    private var reading: Task<Void, Never>?

    var arrived: Int64 { lock.withLock { here } }

    init(length: Int64, open: @escaping @Sendable () async throws -> URLSession.AsyncBytes) {
        self.length = length
        file = FileManager.default.temporaryDirectory.appendingPathComponent("sound-" + UUID().uuidString)
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let place = file
        reading = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let out = try FileHandle(forWritingTo: place)
                defer { try? out.close() }
                var buffer = Data()
                buffer.reserveCapacity(1 << 16)
                for try await byte in try await open() {
                    buffer.append(byte)
                    if buffer.count == 1 << 16 {
                        try out.write(contentsOf: buffer)
                        guard let self else { return }
                        self.add(buffer.count)
                        buffer.removeAll(keepingCapacity: true)
                    }
                }
                try out.write(contentsOf: buffer)
                self?.add(buffer.count, end: true)
            } catch {
                self?.fail(error)
            }
        }
    }

    deinit { close() }

    func close() {
        reading?.cancel()
        try? FileManager.default.removeItem(at: file)
    }

    private func add(_ count: Int, end: Bool = false) {
        lock.withLock {
            here += Int64(count)
            ended = end
        }
    }

    private func fail(_ error: Error) { lock.withLock { failure = error } }

    /// Up to `count` bytes from `offset`, waiting until some are here.
    func read(_ offset: Int64, _ count: Int) async throws -> Data {
        while true {
            let (here, ended, failure) = lock.withLock { (self.here, self.ended, self.failure) }
            if offset < here {
                let from = try FileHandle(forReadingFrom: file)
                defer { try? from.close() }
                try from.seek(toOffset: UInt64(offset))
                return try from.read(upToCount: Int(min(Int64(count), here - offset))) ?? Data()
            }
            if ended { return Data(count: count) }
            if let failure { throw failure }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
    }
}
