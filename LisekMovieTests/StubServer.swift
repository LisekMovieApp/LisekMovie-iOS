import XCTest
@testable import LisekMovie

/// Tokens in memory instead of the Keychain.
final class MemoryTokens: TokenKeeper, @unchecked Sendable {
    private let lock = NSLock()
    private var kept: SessionTokens?

    init(_ tokens: SessionTokens?) { kept = tokens }

    func tokens(for serverId: String) -> SessionTokens? { lock.withLock { kept } }
    func save(_ tokens: SessionTokens?, for serverId: String) { lock.withLock { kept = tokens } }
}

/// Answers the requests of a test's `URLSession` with what `answer` gives for them.
final class StubServer: URLProtocol {
    struct Call {
        var method: String
        /// Path and query.
        var path: String
        var body: String
        var token: String?
    }

    private static let lock = NSLock()
    private static var received: [Call] = []
    private static var answers: (Call) -> (Int, String) = { _ in (404, "") }
    /// Files by path; `ranges`: parts of them can be asked for.
    private static var files: [String: Data] = [:]
    private static var fileType = ""
    private static var ranges = true

    static var calls: [Call] { lock.withLock { received } }

    /// A client signed in on `http://192.168.1.20:8096` whose requests get these answers.
    static func client(_ answer: @escaping (Call) -> (Int, String)) -> ApiClient {
        lock.withLock {
            received = []
            answers = answer
            files = [:]
        }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubServer.self]
        let api = ApiClient(
            info: ClientInfo(client: "Test", device: "Simulator", deviceId: "id", version: "1"),
            configuration: config,
            keeper: MemoryTokens(SessionTokens(access: "old", refresh: "r1"))
        )
        api.session = Session(server: ServerEntry(id: "a", name: "A", url: base.absoluteString), baseURL: base, token: "old", username: "ola")
        return api
    }

    /// A client whose server has these files; other requests get `answer`.
    static func client(
        files: [String: Data], type: String, ranges: Bool = true, _ answer: @escaping (Call) -> (Int, String) = { _ in (404, "") }
    ) -> ApiClient {
        let api = client(answer)
        lock.withLock {
            self.files = files
            fileType = type
            self.ranges = ranges
        }
        return api
    }

    static let base = URL(string: "http://192.168.1.20:8096")!

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let header = request.value(forHTTPHeaderField: "Authorization")
        let call = Call(
            method: request.httpMethod ?? "",
            path: url.path + (url.query.map { "?" + $0 } ?? ""),
            body: Self.body(of: request),
            token: header?.components(separatedBy: "Token=\"").last?.replacingOccurrences(of: "\"", with: "")
        )
        let range = request.value(forHTTPHeaderField: "Range")
        let (status, body, headers) = Self.lock.withLock { () -> (Int, Data, [String: String]) in
            Self.received.append(call)
            if let file = Self.files[url.path] { return Self.part(of: file, range) }
            let (status, text) = Self.answers(call)
            return (status, Data(text.utf8), [:])
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func part(of file: Data, _ range: String?) -> (Int, Data, [String: String]) {
        let type = ["Content-Type": fileType]
        let ends = range?.replacingOccurrences(of: "bytes=", with: "").split(separator: "-").compactMap { Int($0) } ?? []
        guard ranges, ends.count == 2 else { return (200, file, type) }
        guard ends[0] < file.count else { return (416, Data(), [:]) }
        let last = min(ends[1], file.count - 1)
        let place = ["Content-Range": "bytes \(ends[0])-\(last)/\(file.count)"]
        return (206, file.subdata(in: ends[0]..<last + 1), type.merging(place) { a, _ in a })
    }

    /// `URLSession` hands the body to a protocol as a stream.
    static func body(of request: URLRequest) -> String {
        guard let stream = request.httpBodyStream else { return String(decoding: request.httpBody ?? Data(), as: UTF8.self) }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(contentsOf: buffer[0..<count])
        }
        return String(decoding: data, as: UTF8.self)
    }
}
