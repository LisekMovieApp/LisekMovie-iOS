import XCTest
@testable import LisekMovie

@MainActor
final class QualityTests: XCTestCase {
    /// A film above the server's conversion limit plays in the original quality.
    func testARefusedLowerQualityAsksForTheOriginal() async throws {
        let api = StubServer.client { call in
            // The phone's own limits also carry a `max_height`; the bitrate comes only with a lower quality.
            call.body.contains("max_bitrate_kbps")
                ? (403, #"{"error_code":"transcode_limit_exceeded"}"#)
                : (200, #"{"session_id":"s","item_id":"m","stream_url":"/x","mode":"direct_play"}"#)
        }
        let playback = PlaybackController(api: api)
        playback.maxHeight = 1080
        let session = try await playback.open("m", at: 12)
        XCTAssertEqual(session.sessionId, "s")
        XCTAssertNil(playback.maxHeight)
        XCTAssertTrue(playback.originalOnly)
        XCTAssertEqual(StubServer.calls.count, 2)
        XCTAssertTrue(StubServer.calls.last?.body.contains("12") == true)
    }

    /// Without a lower quality to give up, the refusal is an error with its own text.
    func testARefusedOriginalIsAnError() async {
        let api = StubServer.client { _ in (403, #"{"error_code":"transcode_limit_exceeded"}"#) }
        do {
            _ = try await PlaybackController(api: api).open("m", at: nil)
            XCTFail("no error")
        } catch {
            XCTAssertEqual((error as? ApiError)?.userMessage, L.t("error_transcode_limit"))
        }
        XCTAssertEqual(StubServer.calls.count, 1)
    }
}
