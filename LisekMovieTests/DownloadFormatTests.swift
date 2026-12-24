import XCTest
@testable import LisekMovie

final class DownloadFormatTests: XCTestCase {
    /// A file the phone cannot open: the page says why before anything is tapped.
    @MainActor
    func testTheReasonForAClosedFormat() async throws {
        let api = StubServer.client { call in
            switch call.path {
            case "/api/media/mkv/download-ticket": return (200, #"{"url":"/x","file_name":"Film_(2020).MKV","size_bytes":10}"#)
            case "/api/media/mp4/download-ticket": return (200, #"{"url":"/x","file_name":"Film.mp4","size_bytes":10}"#)
            default: return (404, "")
            }
        }
        let app = AppModel(api: api)
        let downloads = Downloads.shared
        for id in ["mkv", "mp4", "gone"] { await downloads.learnFormat(id) }
        XCTAssertEqual(downloads.closedFormat("mkv"), "MKV")
        XCTAssertNil(downloads.closedFormat("mp4"))
        XCTAssertNil(downloads.closedFormat("gone"), "nothing is claimed about an unknown file")
        await downloads.learnFormat("mkv")
        XCTAssertEqual(StubServer.calls.filter { $0.path.contains("/mkv/") }.count, 1, "asked once")

        app.setLanguage("pl", remember: false)
        XCTAssertEqual(L.f("download_format_note", "MKV"), "Nie można pobrać: ten format nie otworzy się na iPhonie (MKV)")
        app.setLanguage("en", remember: false)
        XCTAssertEqual(L.f("download_format_note", "MKV"), "Cannot be downloaded: this format will not open on an iPhone (MKV)")

        do {
            try await downloads.add(Download(itemId: "mkv", serverId: "a", title: "Film"))
            XCTFail("an MKV file was accepted")
        } catch let e as UserMessage {
            XCTAssertTrue(e.text.contains("MKV"))
        }
        XCTAssertNil(downloads.download("mkv"))
    }
}
