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

    static var calls: [Call] { lock.withLock { received } }

    /// A client signed in on `http://192.168.1.20:8096` whose requests get these answers.
    static func client(_ answer: @escaping (Call) -> (Int, String)) -> ApiClient {
        lock.withLock {
            received = []
            answers = answer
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
        let (status, body) = Self.lock.withLock {
            Self.received.append(call)
            return Self.answers(call)
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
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
