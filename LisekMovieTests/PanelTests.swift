import XCTest
@testable import LisekMovie

final class PanelTests: XCTestCase {
    func testATicketIsAPageOfTheServer() async throws {
        let api = StubServer.client { _ in (200, #"{"path":"/open-panel?app=1#abc-DEF_1","expires_in":60}"#) }
        let page = try await api.panelPage(inApp: true)
        XCTAssertEqual(page.absoluteString, "http://192.168.1.20:8096/open-panel?app=1#abc-DEF_1")
        XCTAssertEqual(StubServer.calls.map(\.path), ["/api/admin/panel-ticket"])
        XCTAssertEqual(StubServer.calls.first?.body, #"{"in_app":true}"#)
        XCTAssertEqual(StubServer.calls.first?.token, "old")
    }

    func testAnOlderServerHasNoTickets() async {
        let api = StubServer.client { _ in (404, #"{"error_code":"not_found"}"#) }
        do {
            _ = try await api.panelPage(inApp: false)
            XCTFail("a page")
        } catch {
            XCTAssertEqual((error as? ApiError)?.status, 404)
        }
    }

    func testClosingThePanelEndsItsSessionAndNotTheApps() async {
        let api = StubServer.client { _ in (200, #"{"ok":true}"#) }
        await api.endPanelSession(StubServer.base, token: "panels")
        XCTAssertEqual(StubServer.calls.map(\.path), ["/api/auth/logout"])
        XCTAssertEqual(StubServer.calls.first?.token, "panels")
        XCTAssertEqual(api.session?.token, "old")
    }

    func testOnlyTheServerItselfOpensInThePanel() throws {
        let site = PanelSite(base: StubServer.base)
        XCTAssertEqual(site.signInPage.absoluteString, "http://192.168.1.20:8096/admin")
        XCTAssertTrue(site.owns(try XCTUnwrap(URL(string: "http://192.168.1.20:8096/admin/users?x=1"))))
        for other in ["https://192.168.1.20:8096/", "http://192.168.1.20/", "http://192.168.1.20:8096@evil.example/", "javascript:alert(1)"] {
            XCTAssertFalse(site.owns(try XCTUnwrap(URL(string: other))), other)
        }
        XCTAssertTrue(PanelSite(base: try XCTUnwrap(URL(string: "https://dom.example"))).owns(try XCTUnwrap(URL(string: "https://DOM.example:443/admin"))))
    }
}
