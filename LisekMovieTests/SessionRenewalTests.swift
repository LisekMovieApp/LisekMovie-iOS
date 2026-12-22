import XCTest
@testable import LisekMovie

/// Session renewal against a server that behaves like LisekMovie's API 1.
final class SessionRenewalTests: XCTestCase {
    private var keeper: MemoryTokens!
    private var api: ApiClient!
    private var unauthorized = 0

    @MainActor
    override func setUp() async throws {
        FakeServer.reset()
        keeper = MemoryTokens(SessionTokens(access: "old", refresh: "r1"))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeServer.self]
        api = ApiClient(
            info: ClientInfo(client: "Test", device: "Simulator", deviceId: "id", version: "1"),
            configuration: config,
            keeper: keeper
        )
        let base = try XCTUnwrap(URL(string: "http://192.168.1.20:8096"))
        api.session = Session(server: ServerEntry(id: "a", name: "A", url: base.absoluteString), baseURL: base, token: "old", username: "ola")
        unauthorized = 0
        api.onUnauthorized = { [unowned self] in self.unauthorized += 1 }
    }

    private func failure(_ call: () async throws -> Void) async -> ApiError? {
        do {
            try await call()
            XCTFail("the call should fail")
            return nil
        } catch {
            return error as? ApiError
        }
    }

    func testExpiredTokenIsRenewedOnceForAllCalls() async throws {
        let pictures = api.artworkCache
        let api = self.api!
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<8 { group.addTask { _ = try await api.libraries() } }
            try await group.waitForAll()
        }
        XCTAssertEqual(FakeServer.refreshes, [#"{"refresh_token":"r1"}"#])
        XCTAssertEqual(keeper.tokens(for: "a"), SessionTokens(access: "new", refresh: "r2"))
        XCTAssertEqual(api.session?.token, "new")
        XCTAssertTrue(api.artworkCache === pictures)
        XCTAssertEqual(unauthorized, 0)
    }

    func testRefusedRefreshEndsTheSessionAndIsNotRepeated() async {
        FakeServer.refreshAnswer = .status(401, #"{"error_code":"refresh_token_reused"}"#)
        let first = await failure { _ = try await api.libraries() }
        let second = await failure { _ = try await api.libraries() }
        XCTAssertEqual(first?.status, 401)
        XCTAssertEqual(second?.status, 401)
        XCTAssertEqual(FakeServer.refreshes.count, 1)
        XCTAssertNil(keeper.tokens(for: "a")?.refresh)
        XCTAssertEqual(unauthorized, 2)
    }

    func testServerTroubleKeepsTheSession() async throws {
        FakeServer.refreshAnswer = .status(503, #"{"error_code":"database_unavailable"}"#)
        let down = await failure { _ = try await api.libraries() }
        XCTAssertEqual(down?.status, 503)
        FakeServer.refreshAnswer = .status(429, #"{"error_code":"too_many_attempts","retry_after":30}"#)
        let busy = await failure { _ = try await api.libraries() }
        XCTAssertEqual(busy?.retryAfter, 30)
        FakeServer.refreshAnswer = .lost
        let lost = await failure { _ = try await api.libraries() }
        XCTAssertEqual(lost?.code, "connect")
        XCTAssertEqual(keeper.tokens(for: "a"), SessionTokens(access: "old", refresh: "r1"))
        XCTAssertEqual(unauthorized, 0)
        FakeServer.refreshAnswer = nil
        _ = try await api.libraries()
    }

    func testCancelledCallKeepsTheNewTokens() async throws {
        FakeServer.refreshDelay = 0.3
        let api = self.api!
        let call = Task { try await api.libraries() }
        while FakeServer.refreshes.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        call.cancel()
        _ = await call.result
        XCTAssertEqual(keeper.tokens(for: "a"), SessionTokens(access: "new", refresh: "r2"))
    }

    func testOldServersDoNotRenew() async {
        keeper.save(SessionTokens(access: "old", refresh: nil), for: "a")
        let error = await failure { _ = try await api.libraries() }
        XCTAssertEqual(error?.code, "invalid_token")
        XCTAssertTrue(FakeServer.refreshes.isEmpty)
        XCTAssertEqual(unauthorized, 1)
    }

    func testOtherServersNeverGetTheHeader() async throws {
        _ = await api.picture(try XCTUnwrap(URL(string: "https://pictures.example.com/a.jpg")))
        XCTAssertEqual(FakeServer.headers, [nil])
        XCTAssertTrue(FakeServer.refreshes.isEmpty)
    }
}

private final class MemoryTokens: TokenKeeper, @unchecked Sendable {
    private let lock = NSLock()
    private var kept: SessionTokens?

    init(_ tokens: SessionTokens) { kept = tokens }

    func tokens(for serverId: String) -> SessionTokens? { lock.withLock { kept } }
    func save(_ tokens: SessionTokens?, for serverId: String) { lock.withLock { kept = tokens } }
}

/// Answers every request of the test's `URLSession`; knows the token `new`.
private final class FakeServer: URLProtocol {
    enum Answer {
        case status(Int, String)
        case lost
    }

    private struct State {
        var refreshAnswer: Answer?
        var refreshDelay: TimeInterval = 0
        var refreshes: [String] = []
        var headers: [String?] = []
    }

    private static let lock = NSLock()
    private static var state = State()

    static func reset() { lock.withLock { state = State() } }
    static var refreshes: [String] { lock.withLock { state.refreshes } }
    static var headers: [String?] { lock.withLock { state.headers } }
    static var refreshAnswer: Answer? {
        get { lock.withLock { state.refreshAnswer } }
        set { lock.withLock { state.refreshAnswer = newValue } }
    }
    static var refreshDelay: TimeInterval {
        get { lock.withLock { state.refreshDelay } }
        set { lock.withLock { state.refreshDelay = newValue } }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        if request.url?.path == "/api/auth/refresh" {
            let body = Self.body(of: request)
            Self.lock.withLock { Self.state.refreshes.append(body) }
            Thread.sleep(forTimeInterval: Self.refreshDelay)
            answer(Self.refreshAnswer ?? .status(200, #"{"token":"new","refresh_token":"r2","expires_in":3600,"user":null}"#))
            return
        }
        let header = request.value(forHTTPHeaderField: "Authorization")
        Self.lock.withLock { Self.state.headers.append(header) }
        let known = header?.contains(#"Token="new""#) == true
        answer(known ? .status(200, "[]") : .status(401, #"{"error_code":"invalid_token"}"#))
    }

    private func answer(_ answer: Answer) {
        switch answer {
        case .lost:
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
        case .status(let status, let body):
            guard let url = request.url,
                  let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil) else { return }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    /// `URLSession` hands the body to a protocol as a stream.
    private static func body(of request: URLRequest) -> String {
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
