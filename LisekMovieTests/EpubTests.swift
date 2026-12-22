import XCTest
@testable import LisekMovie

final class EpubTests: XCTestCase {
    /// A ZIP archive with files stored as they are.
    private func zip(_ files: [(String, Data)], method: UInt16 = 0, size: Int? = nil) -> Data {
        var out = Data(), directory = Data()
        func le(_ value: Int, _ bytes: Int) -> Data { Data((0..<bytes).map { UInt8(value >> (8 * $0) & 0xFF) }) }
        for (name, body) in files {
            let offset = out.count
            let sizes = le(body.count, 4) + le(size ?? body.count, 4)
            out += le(0x0403_4b50, 4) + le(20, 2) + le(0, 2) + le(Int(method), 2) + le(0, 8) + sizes + le(name.utf8.count, 2) + le(0, 2)
            out += Data(name.utf8) + body
            directory += le(0x0201_4b50, 4) + le(20, 2) + le(20, 2) + le(0, 2) + le(Int(method), 2) + le(0, 8) + sizes
            directory += le(name.utf8.count, 2) + le(0, 12) + le(offset, 4) + Data(name.utf8)
        }
        let start = out.count
        out += directory + le(0x0605_4b50, 4) + le(0, 4) + le(files.count, 2) + le(files.count, 2) + le(directory.count, 4) + le(start, 4) + le(0, 2)
        return out
    }

    private func book(nav: Bool) -> Data {
        let toc = nav
            ? #"<item id="n" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>"#
            : #"<item id="x" href="toc.ncx" media-type="application/x-dtbncx+xml"/>"#
        let files: [(String, String)] = [
            ("META-INF/container.xml", #"<?xml version="1.0"?><container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OPS/book.opf"/></rootfiles></container>"#),
            ("OPS/book.opf", """
            <package xmlns="http://www.idpf.org/2007/opf"><manifest>\(toc)
            <item id="c" href="cover.svg" media-type="image/svg+xml"/>
            <item id="1" href="text/rozdzia%C5%82%201.xhtml" media-type="application/xhtml+xml"/>
            <item id="2" href="text/2.xhtml" media-type="application/xhtml+xml"/></manifest>
            <spine toc="x"><itemref idref="c"/><itemref idref="1"/><itemref idref="2"/></spine></package>
            """),
            ("OPS/nav.xhtml", """
            <!DOCTYPE html><html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><body>
            <nav epub:type="toc"><ol><li><a href="text/rozdzia%C5%82%201.xhtml">Raz&nbsp;<b>dwa</b></a>
            <ol><li><a href="text/2.xhtml#s">Trzy</a></li></ol></li><li><a href="gone.xhtml">Brak</a></li></ol></nav></body></html>
            """),
            ("OPS/toc.ncx", #"<ncx><navMap><navPoint><navLabel><text>Dwa</text></navLabel><content src="text/2.xhtml"/></navPoint></navMap></ncx>"#),
            ("OPS/text/rozdział 1.xhtml", String(repeating: "a", count: 300)),
            ("OPS/text/2.xhtml", String(repeating: "b", count: 100)),
        ]
        return zip(files.map { ($0.0, Data($0.1.utf8)) })
    }

    func testReadingOrderAndContents() throws {
        let epub = try XCTUnwrap(EpubBook(book(nav: true)))
        XCTAssertEqual(epub.sections.map(\.path), ["OPS/text/rozdział 1.xhtml", "OPS/text/2.xhtml"])
        XCTAssertEqual(epub.sections.map(\.spine), [1, 2], "counted with the cover")
        XCTAssertEqual(epub.contents, [
            .init(label: "Raz dwa", section: 0, anchor: nil, depth: 0),
            .init(label: "Trzy", section: 1, anchor: "s", depth: 1),
        ])
        XCTAssertEqual(epub.section(cfi: "epubcfi(/6/6[x]!/4/2/1:0)"), 1)
        XCTAssertEqual(epub.section(cfi: "epubcfi(/6/2!/4)"), 0)
        XCTAssertEqual(epub.read("OPS/text/2.xhtml")?.count, 100)
        XCTAssertNil(epub.read("../../etc/passwd"))
        XCTAssertEqual(try XCTUnwrap(EpubBook(book(nav: false))).contents.map(\.label), ["Dwa"])
    }

    func testDamagedBooksAreRefused() {
        XCTAssertNil(EpubBook(Data()))
        XCTAssertNil(EpubBook(Data("PK nothing".utf8)))
        let whole = book(nav: true)
        XCTAssertNil(EpubBook(whole.prefix(whole.count / 2)))
        // Every cut of the archive is refused or read, never a crash.
        for n in stride(from: 0, to: whole.count, by: 37) { _ = EpubBook(Data(whole.dropFirst(n))) }
        XCTAssertNil(ZipFile(zip([("a", Data([1, 2, 3]))], method: 8, size: 1 << 30))?.read("a"), "claims to be huge")
    }

    #if canImport(Compression)
    func testPackedFiles() throws {
        // "hello hello hello hello" as raw deflate.
        let packed = try XCTUnwrap(Data(base64Encoded: "y0jNyclXyEAnAQ=="))
        XCTAssertEqual(ZipFile(zip([("a", packed)], method: 8, size: 23))?.read("a").map { String(decoding: $0, as: UTF8.self) }, "hello hello hello hello")
    }
    #endif

    func testPathsStayInTheBook() {
        XCTAssertEqual(EpubBook.resolve("OPS/text", "../img/a%20b.png"), "OPS/img/a b.png")
        XCTAssertEqual(EpubBook.resolve("OPS", "../../../etc/passwd"), "etc/passwd")
        XCTAssertEqual(EpubBook.resolve("OPS", "/a.css"), "a.css")
    }

    func testPlaces() {
        XCTAssertEqual(Locator.epub(spine: 2), "epubcfi(/6/6!/4)")
        XCTAssertEqual(Locator.spine("epubcfi(/6/14[ch05]!/4/2/1:0)"), 6)
        XCTAssertNil(Locator.spine("page:3"))
        XCTAssertEqual(Locator.pos(0.5), "pos:0.50000")
        XCTAssertEqual(Locator.fraction("pos:0.25"), 0.25)
        XCTAssertNil(Locator.fraction("pos:nan"))
        XCTAssertEqual(Locator.page(0), "page:1")
        XCTAssertEqual(Locator.page("page:12"), 11)
        XCTAssertNil(Locator.page("pos:1"))
    }

    func testSharesOfTheBook() {
        let w = SectionWeights([300, 100])
        XCTAssertEqual(w.fraction(1, 0.5), 0.875)
        XCTAssertEqual(w.locate(0.875).section, 1)
        XCTAssertEqual(w.locate(0.875).inside, 0.5)
        XCTAssertEqual(w.inside(0, 0.375), 0.5)
        XCTAssertNil(w.inside(0, 0.9))
        XCTAssertEqual(w.locate(1).section, 1)
    }

    func testTheFileToOpen() {
        let files = [EbookFile(id: "d", reader: "download"), EbookFile(id: "p", reader: "pdf"), EbookFile(id: "e", reader: "epub")]
        var detail = EbookDetail(book: Ebook(id: "b"), files: files)
        XCTAssertEqual(detail.preferredFile?.id, "p")
        detail.book.defaultFileId = "e"
        XCTAssertEqual(detail.preferredFile?.id, "e")
        detail.progress = EbookProgress(fileId: "d")
        XCTAssertEqual(detail.preferredFile?.id, "e", "not one the app cannot show")
    }
}
