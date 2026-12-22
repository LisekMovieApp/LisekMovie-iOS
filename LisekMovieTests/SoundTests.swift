import AVFoundation
import XCTest
@testable import LisekMovie

/// Plays real sound through the app's loader, with a stub in place of the server.
@MainActor
final class SoundTests: XCTestCase {
    /// Frames of silence as the server converts to: MP3, 48 kHz, 256 kbit/s, 24 ms each.
    private func silence(_ frames: Int) -> Data {
        var frame = Data(count: 768)
        frame.replaceSubrange(0..<4, with: [0xFF, 0xFB, 0xD4, 0xC0])
        return (0..<frames).reduce(into: Data()) { out, _ in out += frame }
    }

    private final class Player: SoundPlayer {
        var ends = 0
        override func fileEnded() { ends += 1 }
    }

    /// Long, because the simulator's sound starts late on a busy machine.
    private func wait(_ seconds: Double = 90, until done: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { try? await Task.sleep(nanoseconds: 50_000_000) }
    }

    func testAFilePlaysToItsEnd() async {
        let sound = silence(50)
        let api = StubServer.client(files: ["/api/music/tracks/a/stream": sound], type: "audio/mpeg")
        let player = Player(api: api)
        player.open(at: 0, play: true, converted: false) { _ in SoundSource(url: StubServer.base.appendingPathComponent("api/music/tracks/a/stream")) }
        await wait { player.ends > 0 || player.failed }
        XCTAssertFalse(player.failed)
        XCTAssertEqual(player.ends, 1)
        XCTAssertTrue(StubServer.calls.allSatisfy { $0.token == "old" }, "signed in")
        player.closeItem()
    }

    func testAConvertedStreamPlaysToItsEnd() async {
        // A little shorter than its duration says.
        let api = StubServer.client(files: ["/api/music/tracks/a/stream": silence(49)], type: "audio/mpeg", ranges: false)
        let player = Player(api: api)
        player.open(at: 0, play: true, converted: true) { _ in
            SoundSource(url: StubServer.base.appendingPathComponent("api/music/tracks/a/stream"), convertedSeconds: 1.2)
        }
        await wait { player.ends > 0 || player.failed }
        XCTAssertFalse(player.failed)
        XCTAssertEqual(player.ends, 1)
        XCTAssertEqual(StubServer.calls.filter { $0.path.hasSuffix("/stream") }.count, 1, "converted once")
        player.closeItem()
    }

    func testAMissingFileIsAnError() async {
        let player = Player(api: StubServer.client(files: [:], type: "audio/mpeg"))
        player.open(at: 0, play: true, converted: false) { _ in SoundSource(url: StubServer.base.appendingPathComponent("api/music/tracks/a/stream")) }
        await wait { player.failed }
        XCTAssertTrue(player.failed)
        XCTAssertFalse(player.wanted)
        player.closeItem()
    }
}
