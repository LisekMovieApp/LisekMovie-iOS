import XCTest
@testable import LisekMovie

@MainActor
final class TogetherTests: XCTestCase {
    func testCodesAsPeopleTypeThem() {
        for typed in ["ABC234", " abc 234 ", "abc-234", "http://192.168.1.20:8096/together/ABC234", "https://kino.example/together/abc234/?x=1"] {
            XCTAssertEqual(Together.normalize(typed), "ABC234", typed)
        }
        for wrong in ["", "ABC23", "ABC2345", "ABC10I", "ąbc234", "ßbc234", "http://x/watch/ABC234"] {
            XCTAssertNil(Together.normalize(wrong), wrong)
        }
    }

    func testFramesAreChecked() {
        XCTAssertEqual(Together.read(#"{"type":"command","action":"seek","position":12.5,"by":"Ola\u0007"}"#), .did(.seek, position: 12.5, by: "Ola"))
        XCTAssertEqual(Together.read(#"{"type":"state","playing":true,"position":3}"#), .state(playing: true, position: 3))
        XCTAssertEqual(Together.read(#"{"type":"members","members":[{"user_id":"1","username":"Ola"}]}"#), .members(["Ola"]))
        XCTAssertEqual(Together.read(#"{"type":"error","code":"room_full"}"#), .refused(.full))
        for unknown in [
            #"{"type":"chat","text":"x"}"#, #"{"type":"command","action":"dance","position":1}"#,
            #"{"type":"state","playing":true,"position":-1}"#, #"{"type":"state","playing":"true","position":1}"#, "hello",
        ] {
            XCTAssertNil(Together.read(unknown), unknown)
        }
        XCTAssertEqual(Together.did(.play, 7.5), #"{"position":7.5,"type":"play"}"#)
    }

    private final class Script: TextConnection {
        var frames: [String]
        var sent: [String] = []
        init(_ frames: [String]) { self.frames = frames }
        func next(_ patience: Double) async -> String? { frames.isEmpty ? nil : frames.removeFirst() }
        func send(_ text: String) async { sent.append(text) }
        func close() {}
    }

    private let joined = #"{"type":"joined","code":"ABC234","item_id":"i","title":"Film","members":[{"username":"ola"}],"playing":true,"position":7.5}"#

    func testStaysInTheRoomOverALostConnection() async {
        let first = Script([joined]), second = Script([joined, #"{"type":"error","code":"room_not_found"}"#])
        var connections = [first, second]
        var logins: [String] = []
        let socket = RoomSocket(code: "ABC234", session: { (StubServer.base, "secret") }, checkSession: {}, connect: { url, login in
            XCTAssertEqual(url.path, "/api/syncplay/socket")
            logins.append(login)
            return connections.removeFirst()
        })
        var waits: [Double] = []
        socket.wait = { waits.append($0) }
        socket.did(.pause, 1) // Not in the room yet: told to nobody.
        var heard: [RoomEvent] = []
        await socket.stay {
            heard.append($0)
            if heard.count == 1 {
                socket.did(.play, 7.5)
                socket.did(.seek, 9)
            }
        }
        await socket.said()
        let here = RoomEvent.joined(["ola"], playing: true, position: 7.5)
        XCTAssertEqual(heard, [here, .lost, here, .refused(.notFound)])
        XCTAssertEqual(first.sent, [#"{"position":7.5,"type":"play"}"#, #"{"position":9,"type":"seek"}"#])
        XCTAssertEqual(second.sent, [])
        XCTAssertEqual(waits, [1])
        XCTAssertEqual(logins, Array(repeating: #"{"code":"ABC234","token":"secret"}"#, count: 2))
    }

    func testATokenRenewedMeanwhileIsTriedOnce() async {
        var opened = 0
        let socket = RoomSocket(code: "ABC234", session: { (StubServer.base, "old") }, checkSession: {}, connect: { _, _ in
            opened += 1
            return Script([#"{"type":"error","code":"unauthorized"}"#])
        })
        var heard: [RoomEvent] = []
        await socket.stay { heard.append($0) }
        XCTAssertEqual(heard, [.refused(.signedOut)])
        XCTAssertEqual(opened, 2)
    }

    // MARK: The player follows

    /// Calls the follower back like the real player.
    private final class Screen: FollowingPlayer {
        var isOpen = true
        var isGoing = false
        var place = 0.0
        var length = 100.0
        var seeks: [Double] = []
        weak var room: RoomFollower?

        func follow(to seconds: Double) {
            seeks.append(seconds)
            place = seconds
        }

        func follow(playing: Bool) {
            guard isGoing != playing else { return }
            isGoing = playing
            room?.playingChanged(playing)
        }

        /// The viewer moves the video.
        func move(to seconds: Double) {
            place = seconds
            room?.moved(to: seconds)
        }
    }

    private var now = 0.0
    private var told: [String] = []

    private func seat() -> (Screen, RoomFollower) {
        let screen = Screen()
        let room = RoomFollower(screen, clock: { [unowned self] in self.now }) { [unowned self] in self.told.append("\($0.rawValue) \($1)") }
        screen.room = room
        return (screen, room)
    }

    func testWaitsForTheRoomAndGoesWhereItIs() {
        let (screen, room) = seat()
        XCTAssertFalse(room.opening())
        room.be(playing: true, position: 20, commanded: true)
        XCTAssertEqual(screen.seeks, [], "not before the stream is ready")
        now += 3
        room.ready()
        XCTAssertEqual(screen.seeks, [23])
        XCTAssertTrue(screen.isGoing)
        XCTAssertEqual(told, [], "following is not told back")
        XCTAssertTrue(room.opening(), "a new stream opens as the room is")
    }

    func testTellsWhatTheViewerDoes() {
        let (screen, room) = seat()
        _ = room.opening()
        room.be(playing: false, position: 0, commanded: true)
        room.ready()
        screen.follow(playing: true)
        screen.move(to: 40)
        screen.follow(playing: false)
        XCTAssertEqual(told, ["play 0.0", "seek 40.0", "pause 40.0"])
        room.be(playing: false, position: 40, commanded: false)
        XCTAssertEqual(told.count, 3, "what the room repeats changes nothing")
        XCTAssertEqual(screen.seeks, [])
    }

    func testOthersMoveThePlayer() {
        let (screen, room) = seat()
        _ = room.opening()
        room.be(playing: false, position: 0, commanded: true)
        room.ready()
        room.did(.seek, 30)
        XCTAssertEqual(screen.place, 30)
        XCTAssertFalse(screen.isGoing)
        room.did(.play, 30)
        XCTAssertTrue(screen.isGoing)
        room.did(.seek, 500)
        XCTAssertEqual(screen.place, 99, "before the end, though the room's clock runs on")
        XCTAssertEqual(told, [])
    }

    func testSmallDriftIsLeftAndCorrectionsAreRare() {
        let (screen, room) = seat()
        _ = room.opening()
        room.be(playing: true, position: 10, commanded: true)
        room.ready()
        screen.seeks = []
        now += 60
        screen.place = 12
        room.be(playing: true, position: 10, commanded: false)
        XCTAssertEqual(screen.seeks, [])
        screen.place = 5
        room.be(playing: true, position: 10, commanded: false)
        screen.place = 5
        now += 10
        room.be(playing: true, position: 20, commanded: false)
        XCTAssertEqual(screen.seeks, [10], "once in 20 seconds")
    }

    func testAloneAndAway() {
        let (screen, room) = seat()
        _ = room.opening()
        room.alone()
        XCTAssertTrue(screen.isGoing, "refused: goes on alone")
        screen.follow(playing: false)
        room.be(playing: true, position: 10, commanded: true)
        room.ready()
        room.away()
        screen.follow(playing: false)
        XCTAssertEqual(told, [], "leaving the app does not pause the others")
        room.be(playing: true, position: 60, commanded: true)
        XCTAssertEqual(screen.place, 60)
        XCTAssertTrue(screen.isGoing)
    }
}
