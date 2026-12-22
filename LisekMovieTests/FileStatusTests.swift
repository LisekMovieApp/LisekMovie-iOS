import XCTest
@testable import LisekMovie

final class FileStatusTests: XCTestCase {
    private func read<T: Decodable>(_ type: T.Type, _ text: String) throws -> T {
        try ApiClient.decoder.decode(type, from: Data(text.utf8))
    }

    func testMissingWinsAndSeriesCardsAreMarked() throws {
        let marks = FileMarks(try read(FileFlags.self, #"""
        {"reuploaded":[{"id":"e1","series_item_id":"s1","reuploaded_at":"2026-12-21T09:00:00Z","missing":false},
        {"id":"m1","series_item_id":null,"missing":true}],"missing":["m1","m2"],"later":1}
        """#))
        XCTAssertEqual(marks.of("e1"), .reuploaded)
        XCTAssertEqual(marks.of("s1"), .reuploaded)
        XCTAssertEqual(marks.of("m1"), .missing)
        XCTAssertEqual(marks.of("m2"), .missing)
        XCTAssertNil(marks.of("x"))
    }

    func testOnlyKnownFactsThatDifferAreListed() throws {
        let status = try read(FileStatus.self, #"""
        {"state":null,"missing_since":null,"reuploaded_at":"2026-12-21T09:00:00Z","reupload_change":{
        "before":{"height":720,"size":100,"video_codec":"h264","duration":5400.2},
        "after":{"height":1080,"size":null,"video_codec":"H264","duration":5400.9}}}
        """#)
        XCTAssertEqual(status.mark, .reuploaded)
        XCTAssertEqual(status.reuploadChange?.differences, [.height(720, 1080)])
        XCTAssertEqual(status.reuploadDay, Date(timeIntervalSince1970: 1_797_843_600))
        XCTAssertEqual(ReuploadChange().differences, [])
    }

    func testAMissingFile() throws {
        XCTAssertEqual(try read(FileStatus.self, #"{"state":"missing","reuploaded_at":"2026-12-21T09:00:00Z"}"#).mark, .missing)
        XCTAssertNil(try read(FileStatus.self, "{}").mark)
    }

    /// Servers without the feature are not asked, and nothing is marked.
    func testOlderServers() async throws {
        let api = StubServer.client { call in
            call.path == "/api/client/hello" ? (200, #"{"product":"lisek-server","features":[]}"#) : (500, "")
        }
        let status = try await api.fileStatus("a")
        XCTAssertNil(status)
        let flags = try await api.fileFlags()
        XCTAssertEqual(FileMarks(flags), FileMarks())
        XCTAssertEqual(StubServer.calls.map(\.path), ["/api/client/hello"])
    }
}
