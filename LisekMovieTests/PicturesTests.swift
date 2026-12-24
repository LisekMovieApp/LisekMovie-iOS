import XCTest
@testable import LisekMovie

final class PicturesTests: XCTestCase {
    private let base = URL(string: "http://192.168.1.20:8096/lisek")!
    private let hello = ClientHello(product: "lisek-server", features: ["image_variants"], imageVariants: [320, 640, 1280])

    private func variant(_ path: String, _ width: Int, _ height: Int, _ from: ClientHello? = nil) -> String? {
        (from ?? hello).variant(of: ApiClient.join(base, path)!, base: base, width: width, height: height)?.query
    }

    func testTheSmallestWidthThatCovers() {
        XCTAssertEqual(variant("api/media/a/poster", 200, 300), "w=320")
        XCTAssertEqual(variant("api/media/a/poster", 200, 600), "w=640", "the height counts too")
        XCTAssertEqual(variant("api/media/a/backdrop", 320, 400), "w=1280")
        XCTAssertEqual(variant("api/media/a/thumb", 320, 180), "w=320")
        XCTAssertNil(variant("api/media/a/poster", 1300, 300), "larger than all: the original")
    }

    func testOnlyPlainArtworkOfThisServer() {
        XCTAssertNil(variant("api/media/a/poster?v=2", 200, 300))
        XCTAssertNil(variant("api/media/a/logo", 200, 300))
        XCTAssertNil(variant("api/users/a/avatar", 200, 300))
        XCTAssertNil(hello.variant(of: URL(string: "https://example.com/api/media/a/poster")!, base: base, width: 200, height: 300))
        XCTAssertNil(variant("api/media/a/poster", 200, 300, ClientHello(product: "lisek-server", imageVariants: [320])), "older server")
        XCTAssertNil(variant("api/media/a/poster", 0, 0))
    }

    func testSeekPreviewTiles() throws {
        let json = #"{"interval_seconds":10,"width":320,"height":180,"columns":10,"rows":10,"count":150,"sheets":["/a","/b"]}"#
        let m = try ApiClient.decoder.decode(TrickplayManifest.self, from: Data(json.utf8))
        XCTAssertEqual(m.tile(at: 0), .init(sheet: 0, x: 0, y: 0, width: 320, height: 180))
        XCTAssertEqual(m.tile(at: 129), .init(sheet: 0, x: 640, y: 180, width: 320, height: 180))
        XCTAssertEqual(m.tile(at: 1010), .init(sheet: 1, x: 320, y: 0, width: 320, height: 180))
        XCTAssertEqual(m.tile(at: 1e12)?.sheet, 1, "the last one after the end")
        XCTAssertNil(m.tile(at: -1))
        XCTAssertNil(m.tile(at: .nan))
        XCTAssertNil(TrickplayManifest().tile(at: 1))
    }

    func testTheServerIsAskedOnceWhatItCanDo() async {
        let api = StubServer.client { _ in (200, #"{"product":"lisek-server","features":["image_variants"]}"#) }
        let first = await api.has("image_variants")
        let second = await api.has("remote_commands")
        XCTAssertTrue(first)
        XCTAssertFalse(second)
        XCTAssertEqual(StubServer.calls.count, 1)
    }
}
