import XCTest
@testable import LisekMovie

final class RemoteTests: XCTestCase {
    private static func id(_ n: Int) -> String { "1a2b3c4d-0000-4000-8000-" + String(format: "%012d", n) }

    private static func frame(_ params: String, _ n: Int = 1) -> String {
        #"{"type":"remote_command","v":1,"id":"\#(id(n))",\#(params)}"#
    }

    private func command(_ params: String) -> RemoteCommand? {
        guard case .command(_, let command) = RemoteProtocol.read(Self.frame(params)) else { return nil }
        return command
    }

    private func refusal(_ text: String) -> RemoteOutcome? {
        guard case .refused(_, let reason) = RemoteProtocol.read(text) else { return nil }
        return reason
    }

    func testSimpleCommands() {
        XCTAssertEqual(command(#""command":"pause""#), .pause)
        XCTAssertEqual(command(#""command":"resume""#), .resume)
        XCTAssertEqual(command(#""command":"reload""#), .reload)
        XCTAssertEqual(command(#""command":"stop""#), .stop(nil))
        XCTAssertEqual(command(#""command":"goto_home","note":"Przerwa\u0007""#), .gotoHome(RemoteNotice(text: "Przerwa", seconds: 8)))
    }

    func testParametersAreChecked() {
        XCTAssertEqual(command(#""command":"seek","seconds":-30"#), .seek(-30))
        XCTAssertEqual(command(#""command":"seek","seconds":20.0"#), .seek(20), "as the server writes it")
        for bad in ["0", "3601", "-3601", "0.2", "1e300", "\"10\"", "null", "[]", "true"] {
            XCTAssertEqual(refusal(Self.frame(#""command":"seek","seconds":\#(bad)"#)), .badParameters, bad)
        }
        XCTAssertEqual(refusal(Self.frame(#""command":"message","text":" \n""#)), .badParameters)
        XCTAssertEqual(refusal(Self.frame(#""command":"message","text":"a","duration_seconds":"x""#)), .badParameters)
    }

    func testMessagesArePlainAndBounded() {
        let title = String(repeating: #"t\u202e"#, count: 200), text = String(repeating: "ż", count: 900)
        XCTAssertEqual(
            command(#""command":"message","title":"\#(title)","text":"\#(text)","level":"warning","duration_seconds":9999,"pause_video":true"#),
            .message(RemoteNotice(
                title: String(repeating: "t", count: 80), text: String(repeating: "ż", count: 500),
                warning: true, seconds: 300, pauseVideo: true
            ))
        )
        XCTAssertEqual(command(#""command":"message","text":"<b>a</b>\nb""#), .message(RemoteNotice(text: "<b>a</b>\nb", seconds: 10)))
    }

    func testUnknownThings() {
        XCTAssertEqual(refusal(Self.frame(#""command":"dance""#)), .unsupported)
        XCTAssertEqual(refusal(#"{"type":"remote_command","v":2,"id":"\#(Self.id(1))","command":"pause"}"#), .unsupported)
        for text in ["", "[]", "{}", #"{"type":"library_changed"}"#, #"{"type":"remote_command","v":1,"id":"x","command":"pause"}"#] {
            XCTAssertEqual(RemoteProtocol.read(text), .other, text)
        }
    }

    func testRepeatsAndWaits() {
        var seen = SeenCommands(kept: 2)
        XCTAssertEqual(["a", "a", "b", "c", "a"].map { seen.add($0) }, [true, false, true, true, true])
        var backoff = Backoff()
        XCTAssertEqual((0..<7).map { _ in backoff.next() }, [2, 4, 8, 16, 32, 60, 60])
        backoff.reset()
        XCTAssertEqual(backoff.next(), 2)
    }

    /// Plays back frames instead of a network connection.
    private final class Script: TextConnection {
        var frames: [String]
        var sent: [String] = []
        init(_ frames: [String]) { self.frames = frames }
        func next(_ patience: Double) async -> String? { frames.isEmpty ? nil : frames.removeFirst() }
        func send(_ text: String) async { sent.append(text) }
        func close() {}
    }

    private func json(_ text: String) -> [String: String] {
        let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
        return object.mapValues { "\($0)" }
    }

    func testCommandsAreCarriedOutOnceAndAnswered() async {
        let first = Script([
            #"{"type":"ready"}"#,
            Self.frame(#""command":"pause""#, 1),
            Self.frame(#""command":"pause""#, 1),
            Self.frame(#""command":"dance""#, 2),
        ])
        let second = Script([#"{"type":"ready"}"#, Self.frame(#""command":"pause""#, 1), Self.frame(#""command":"resume""#, 3)])
        var connections = [first, second]
        var logins: [String] = []
        var signedIn = true
        let socket = RemoteSocket(
            session: { signedIn ? (StubServer.base, "t\(logins.count)") : nil },
            hello: { _ in ClientHello(product: "lisek-server", features: ["remote_commands"]) },
            checkSession: {},
            connect: { url, login in
                XCTAssertEqual(url.path, "/api/notifications/socket")
                logins.append(login)
                return connections.removeFirst()
            }
        )
        var waits: [Double] = []
        socket.wait = { waits.append($0); if connections.isEmpty { signedIn = false } }
        var done: [RemoteCommand] = []
        await socket.listen { done.append($0); return $0 == .pause ? .nothingPlaying : .playing }

        XCTAssertEqual(done, [.pause, .resume])
        XCTAssertEqual(waits, [2, 2], "a connection that was ready starts the waits again")
        XCTAssertEqual(json(logins[1])["token"], "t1", "the newest token")
        XCTAssertEqual(json(logins[0])["app"], "ios")
        XCTAssertEqual(first.sent.count, 2)
        XCTAssertEqual(json(first.sent[0])["error"], "nothing_playing")
        XCTAssertEqual(json(first.sent[0])["state"], "idle")
        XCTAssertEqual(json(first.sent[1])["error"], "unsupported")
        XCTAssertEqual(json(second.sent[0])["state"], "playing")
        XCTAssertNil(json(second.sent[0])["error"])
    }

    func testNoConnectionToServersWithoutTheFeature() async {
        for answer: Result<ClientHello, ApiError> in [
            .success(ClientHello(product: "lisek-server", features: [])),
            .failure(ApiError(status: 404)),
            .failure(ApiError(status: 200, code: "decode")),
        ] {
            let socket = RemoteSocket(
                session: { (StubServer.base, "t") },
                hello: { _ in try answer.get() },
                checkSession: {},
                connect: { _, _ in XCTFail("connected"); return Script([]) }
            )
            socket.wait = { _ in XCTFail("tried again") }
            await socket.listen { _ in .failed }
        }
    }
}
