import XCTest
@testable import LisekMovie

final class LiveTvTests: XCTestCase {
    private let own = #"[{"id":"1","name":"Lisek","has_logo":true,"now":{"title":"Film","starts_at":"2026-12-09T18:00:00.123Z","ends_at":"2026-12-09T20:00:00+00:00"}}]"#
    private let iptv = #"[{"id":"1","name":"News","number":"7","group_title":"Info","logo_url":"/api/livetv/channels/1/logo"}]"#

    func testOwnChannelsComeFirst() async throws {
        let api = StubServer.client { [own, iptv] in $0.path == "/api/tv/channels" ? (200, own) : (200, iptv) }
        let channels = try await api.liveChannels()
        XCTAssertEqual(channels.map(\.id), ["own-1", "iptv-1"], "told apart")
        XCTAssertEqual(channels.map(\.logoUrl), ["/api/tv/channels/1/logo", "/api/livetv/channels/1/logo"])
        XCTAssertEqual(channels[1].title, "7  News")
        let program = try XCTUnwrap(channels[0].now)
        let start = try XCTUnwrap(program.start)
        XCTAssertEqual(program.progress(at: start.addingTimeInterval(3600)), 0.5)
        XCTAssertNil(LiveProgram(title: "x", startsAt: "soon").progress(at: start))
    }

    func testOneBrokenSourceDoesNotHideTheOther() async throws {
        var api = StubServer.client { [iptv] in $0.path == "/api/tv/channels" ? (500, "") : (200, iptv) }
        let names = try await api.liveChannels().map(\.name)
        XCTAssertEqual(names, ["News"])
        api = StubServer.client { _ in (404, "") }
        do {
            _ = try await api.liveChannels()
            XCTFail("nothing to show")
        } catch {}
        let available = await api.liveTvAvailable()
        XCTAssertFalse(available, "an older server")
    }

    func testPlayAndStop() async throws {
        let api = StubServer.client { $0.path.hasSuffix("/play") ? (200, #"{"session_id":"s 1","stream_url":"/x.m3u8"}"#) : (204, "") }
        let channel = LiveChannel(channelId: "a/b")
        let session = try await api.playLive(channel, transcode: true)
        await api.stopLive(session, own: false)
        XCTAssertEqual(StubServer.calls.count, 2)
        XCTAssertTrue(StubServer.calls[0].path.hasPrefix("/api/livetv/channels/"))
        XCTAssertTrue(StubServer.calls[1].path.hasPrefix("/api/livetv/sessions/"))
    }

    func testReasons() {
        XCTAssertEqual(LiveChannel.problem(ApiError(status: 503, code: "tv_capacity_reached")), "live_capacity")
        XCTAssertEqual(LiveChannel.problem(ApiError(status: 404, code: "other")), "live_not_found")
        XCTAssertEqual(LiveChannel.problem(ApiError(status: 403, code: nil)), "live_forbidden")
        XCTAssertEqual(LiveChannel.problem(nil), "live_failed")
    }
}
