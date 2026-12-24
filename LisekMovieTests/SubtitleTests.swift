import XCTest
@testable import LisekMovie

final class SubtitleTests: XCTestCase {
    private func track(_ id: String, _ language: String?, forced: Bool = false, kind: String = "text", title: String? = nil, first: Bool = false) -> SubtitleTrack {
        SubtitleTrack(id: id, language: language, title: title, kind: kind, forced: forced, isDefault: first, external: id.hasPrefix("x"))
    }

    func testTracksOfAPlaybackStart() throws {
        let start = try ApiClient.decoder.decode(StartResponse.self, from: Data(#"""
        {"session_id":"s","item_id":"i","stream_url":"/x","hls":false,"selected_audio_stream_index":1,"selected_subtitle":null,"subtitle_delivery":null,
        "audio_tracks":[{"index":1,"codec":"ac3","language":"pol","title":"Lektor","channels":6,"channel_layout":"5.1","is_default":true}],
        "subtitle_tracks":[{"id":"x0","language":"pol","title":null,"codec":"srt","kind":"text","forced":true,"is_default":false,"external":true,
        "url":"/api/playback/s/subtitles/x0.vtt?ticket=t","hls_rendition":null}]}
        """#.utf8))
        XCTAssertEqual(start.audioTracks?.first?.label(in: "pl"), "Polski · Lektor · AC3 5.1")
        let subtitle = try XCTUnwrap(start.subtitleTracks?.first)
        XCTAssertEqual(subtitle.label(in: "pl", forcedWord: "wymuszone"), "Polski · wymuszone")
        XCTAssertEqual(subtitle.external, true)
        XCTAssertEqual(track("s3", nil).label(in: "pl", forcedWord: "wymuszone"), "s3")
        XCTAssertEqual(track("s3", "pol", forced: true, title: "pol (forced)").label(in: "en", forcedWord: "forced"), "Polish · forced")
    }

    func testLanguages() {
        XCTAssertTrue(TrackLanguage.same("pol", "pl-PL"))
        XCTAssertTrue(TrackLanguage.same("ger", "deu"))
        XCTAssertFalse(TrackLanguage.same("pol", "eng"))
        XCTAssertFalse(TrackLanguage.same("und", "und"), "unknown is not a language")
        XCTAssertFalse(TrackLanguage.same(nil, nil))
    }

    func testOnlyForcedOnesComeByThemselves() {
        let tracks = [
            track("s2", "eng", first: true), track("s3", "pol"), track("s4", "pol", forced: true),
            track("s5", "eng", forced: true), track("s6", "ger", forced: true, kind: "image"),
        ]
        func automatic(_ language: String?, _ app: String) -> String? { SubtitleTrack.automatic(tracks, language: language, app: app)?.id }
        XCTAssertEqual(automatic(nil, "pl"), "s4")
        XCTAssertEqual(automatic(nil, "en"), "s5")
        XCTAssertNil(automatic(nil, "de"), "pictures cost a conversion")
        XCTAssertEqual(automatic("pl", "en"), "s3", "the language picked before")
        XCTAssertEqual(automatic("fr", "pl"), "s4", "a language this film does not have")
        XCTAssertNil(SubtitleTrack.automatic([track("s2", "eng")], language: nil, app: "pl"))
    }

    func testThePlayersChoices() {
        let full = track("s2", "pol"), forced = track("s3", "pol", forced: true), sdh = track("s4", "eng"), plain = track("x0", "eng")
        let tracks = [full, forced, sdh, plain]
        let options = [
            SubtitleOption(language: "en", forced: false), SubtitleOption(language: "en-US", forced: false),
            SubtitleOption(language: "pl", forced: false), SubtitleOption(language: "pl", forced: true),
        ]
        XCTAssertEqual(tracks.map { SubtitleOption.index(of: $0, in: tracks, options) }, [2, 3, 0, 1])
        XCTAssertNil(SubtitleOption.index(of: sdh, in: tracks, Array(options.dropFirst())), "one of two is gone: no guessing")
        let nameless = [track("s2", nil), track("s3", nil)]
        let unknown = [SubtitleOption(language: nil, forced: false), SubtitleOption(language: nil, forced: false)]
        XCTAssertEqual(SubtitleOption.index(of: nameless[1], in: nameless, unknown), 1)
        XCTAssertNil(SubtitleOption.index(of: full, in: [full], []))
    }

    func testReadingWebVtt() {
        let cues = Cue.parse("WEBVTT\r\n\r\nNOTE zażółć\r\n\r\n1\r\n00:01.500 --> 00:03.000 line:85%\r\n<i>Lis &amp; sowa</i>\r\n{\\an8}Noc\r\n\r\n"
            + "01:00:02.000 --> 01:00:01.000\r\nźle\r\n\r\n00:00:02.000 --> 00:00:04.000\r\nDrugi\r\n\r\n00:09.000 --> 00:10.000\r\n<b></b>\r\n")
        XCTAssertEqual(cues, [Cue(start: 1.5, end: 3, text: "Lis & sowa\nNoc"), Cue(start: 2, end: 4, text: "Drugi")])
        XCTAssertNil(Cue.text(cues, at: 1))
        XCTAssertEqual(Cue.text(cues, at: 1.5), "Lis & sowa\nNoc")
        XCTAssertEqual(Cue.text(cues, at: 2.5), "Lis & sowa\nNoc\nDrugi")
        XCTAssertEqual(Cue.text(cues, at: 3), "Drugi")
        XCTAssertNil(Cue.text(cues, at: 4))
        XCTAssertEqual(Cue.parse("<html>"), [])
    }
}
