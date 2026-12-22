import XCTest
@testable import LisekMovie

final class DownloadTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func testPartsCoverTheFile() {
        let parts = DownloadParts(total: 25, size: 10)
        XCTAssertEqual((0..<parts.count).map(parts.header), ["bytes=0-9", "bytes=10-19", "bytes=20-24"])
        XCTAssertEqual(DownloadParts(total: 20, size: 10).count, 2)
        XCTAssertEqual(DownloadParts(total: 0).count, 0)
    }

    func testPartsAreJoinedInOrderAndGoOnAfterABreak() throws {
        let files = DownloadFiles(root: root)
        let d = Download(itemId: "a", serverId: "http://192.168.1.20:8096", title: "Film", fileName: "Film.mp4")
        let parts = DownloadParts(total: 25, size: 10)
        try FileManager.default.createDirectory(at: files.folder(d.id), withIntermediateDirectories: true)
        func arrive(_ n: Int, _ text: String) throws { try Data(text.utf8).write(to: files.part(d.id, n)) }

        XCTAssertEqual(files.missing(d.id, parts), [0, 1, 2])
        try arrive(0, "0123456789")
        try arrive(2, "KLMNO")
        XCTAssertEqual(files.missing(d.id, parts), [1])
        XCTAssertEqual(files.arrived(d.id, parts), 15)
        XCTAssertFalse(try files.join(d.id, parts))
        XCTAssertEqual(files.missing(d.id, parts), [1], "a joined part stays here")

        try arrive(1, "ABC")
        XCTAssertEqual(files.missing(d.id, parts), [1], "cut off")
        try arrive(1, "ABCDEFGHIJ")
        XCTAssertTrue(try files.join(d.id, parts))
        XCTAssertEqual(files.missing(d.id, parts), [])
        try files.finish(d)
        XCTAssertEqual(try String(contentsOf: files.video(d), encoding: .utf8), "0123456789ABCDEFGHIJKLMNO")

        files.keepOnly([d.id])
        XCTAssertGreaterThan(files.length(files.video(d)), 0)
        files.keepOnly([])
        XCTAssertEqual(files.length(files.video(d)), 0)
    }

    func testNamesStayInTheirFolder() {
        XCTAssertFalse(DownloadFiles.safe("../../etc").contains("/"))
        XCTAssertFalse(DownloadFiles.safe("../../etc").contains(".."))
        XCTAssertEqual(DownloadFiles.safe(".."), "_")
        XCTAssertEqual(DownloadFiles.safe(""), "_")
        XCTAssertEqual(Download.fileExtension("a.b.MP4"), "mp4")
        XCTAssertEqual(Download.fileExtension("a./../x"), "x")
    }

    func testWhatThePhoneOpens() {
        XCTAssertTrue(Download.opens("Film.MP4"))
        XCTAssertFalse(Download.opens("Film.mkv"))
        XCTAssertFalse(Download.opens("Film"))
        XCTAssertEqual(Download.sizeText(1_503_238_553), "1.4 GB")
        XCTAssertEqual(Download.sizeText(734_003_200), "700 MB")
    }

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
