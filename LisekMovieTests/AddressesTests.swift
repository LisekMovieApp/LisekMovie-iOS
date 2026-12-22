import XCTest
@testable import LisekMovie

final class AddressesTests: XCTestCase {
    private func url(_ text: String) throws -> URL { try XCTUnwrap(Addresses.normalize(text), text) }

    func testPlainHttpOnlyInPrivateNetworks() throws {
        let allowed = [
            "192.168.1.20", "10.0.0.5", "172.16.0.1", "172.31.255.254", "169.254.1.1", "127.0.0.1",
            "100.64.0.1", "100.127.255.254", "[fd00::1]", "[fe80::1]", "[::1]",
            "localhost", "nas", "nas.local", "nas.lan", "nas.home.arpa", "NAS.LOCAL",
        ]
        for host in allowed { XCTAssertTrue(Addresses.cleartextAllowed(try url("http://\(host):8096")), host) }
        let refused = [
            "8.8.8.8", "172.15.0.1", "172.32.0.1", "192.169.1.1", "100.63.0.1", "100.128.0.1", "11.0.0.1",
            "[2001:db8::1]", "movies.example.com", "nas.local.example.com", "10.0.0.5.example.com",
        ]
        for host in refused {
            XCTAssertFalse(Addresses.cleartextAllowed(try url("http://\(host):8096")), host)
            XCTAssertTrue(Addresses.cleartextAllowed(try url("https://\(host)")), host)
        }
    }

    func testDefaultPortIsTriedFirstForHttp() {
        XCTAssertEqual(
            Addresses.candidates("192.168.1.20").map(\.absoluteString),
            ["http://192.168.1.20:8096", "http://192.168.1.20"]
        )
        XCTAssertEqual(Addresses.candidates("192.168.1.20:80").map(\.absoluteString), ["http://192.168.1.20:80"])
    }

    func testWaitText() {
        XCTAssertEqual(ApiError.waitText(45), "45 s")
        XCTAssertEqual(ApiError.waitText(60), "1 min")
        XCTAssertEqual(ApiError.waitText(61), "2 min")
        XCTAssertEqual(ApiError.waitText(900), "15 min")
    }
}
