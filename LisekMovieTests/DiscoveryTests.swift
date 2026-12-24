import XCTest
@testable import LisekMovie

final class DiscoveryTests: XCTestCase {
    private func announced(_ id: String? = "abc", _ ips: [String] = ["192.168.1.20"]) -> Announcement {
        Announcement.read(instance: "Salon", ips: ips, port: 8096, txt: id.map { ["id": $0] } ?? [:])!
    }

    func testFullRecord() {
        let found = Announcement.read(
            instance: "Salon",
            ips: ["fd00::5", "192.168.1.20%en0", "fe80::1%en0"],
            port: 8096,
            txt: ["id": "abc", "name": "Dom", "version": "1.2.0", "api": "1", "path": "/api", "scheme": "http"]
        )
        XCTAssertEqual(found?.serverId, "abc")
        XCTAssertEqual(found?.name, "Dom")
        XCTAssertEqual(found?.addresses.map(Addresses.key), ["http://192.168.1.20:8096", "http://[fd00::5]:8096"])
    }

    func testBareAndHttpsRecords() {
        XCTAssertEqual(announced(nil).name, "Salon")
        XCTAssertNil(announced(nil).serverId)
        let https = Announcement.read(instance: nil, ips: ["192.168.1.20"], port: 443, txt: ["scheme": "https"])
        XCTAssertEqual(https?.name, "LisekMovie")
        XCTAssertEqual(https?.addresses.first?.scheme, "https")
    }

    func testUnusableRecords() {
        func read(_ ips: [String], port: Int = 80, _ txt: [String: String] = [:]) -> Announcement? {
            Announcement.read(instance: "x", ips: ips, port: port, txt: txt)
        }
        XCTAssertNil(read(["8.8.8.8"]), "public address")
        XCTAssertNil(read(["192.168.1.20"], port: 0), "no port")
        XCTAssertNil(read(["192.168.1.20"], ["scheme": "file"]), "scheme")
        XCTAssertNil(read(["fe80::1%en0"]), "link-local")
        XCTAssertNil(read(["dom"]), "not an address")
        XCTAssertNil(read([]), "nothing resolved")
    }

    func testNamesAreOnePlainLine() {
        XCTAssertEqual(PlainText.line(" Dom\n\u{202e}<b>x</b>\u{7} ", 60), "Dom<b>x</b>")
        XCTAssertEqual(PlainText.line(String(repeating: "ą", count: 500), 60).count, 60)
    }

    func testTheServerMustAnswerAsAnnounced() async {
        let lisek = ClientHello(product: "lisek-server", serverId: "abc", serverName: "Dom")
        let found = await announced().check { _ in lisek }
        XCTAssertEqual(found?.name, "Dom")
        XCTAssertEqual(found?.id, "abc")
        let other = await announced("other").check { _ in lisek }
        XCTAssertNil(other, "another server")
        let product = await announced().check { _ in ClientHello(product: "something") }
        XCTAssertNil(product, "another product")
        let second = await announced("abc", ["10.0.0.1", "192.168.1.20"]).check {
            if $0.host == "10.0.0.1" { throw ApiError(status: 0, code: "connect") }
            return lisek
        }
        XCTAssertEqual(second?.address.host, "192.168.1.20")
    }

    func testOneEntryPerServer() {
        let a = URL(string: "http://192.168.1.20:8096")!, b = URL(string: "http://10.0.0.7:8096")!
        let list = [FoundServer]()
            .with(FoundServer(id: "1", name: "Salon", address: a))
            .with(FoundServer(id: "2", name: "dom", address: a))
            .with(FoundServer(id: "1", name: "Salon", address: b))
        XCTAssertEqual(list.map(\.id), ["2", "1"])
        XCTAssertEqual(list.last?.address, b)
    }
}
