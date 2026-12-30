import Foundation

// The administrator's panel (UI/Panel) is the server's web app. Its session is a cookie of
// its own: the app asks for a ticket (`POST /api/admin/panel-ticket`, feature `panel_ticket`)
// and opens the page it gets, which trades the ticket for the cookie. The app's own tokens
// never reach a page.

struct PanelTicketRequest: Encodable {
    /// The panel opens in this app: its session belongs to this device.
    var inApp: Bool
}

struct PanelTicket: Decodable {
    /// `/open-panel?app=1#...`: works once, for a minute.
    var path: String
}

/// The web panel of the server at `base`.
struct PanelSite: Equatable {
    static let sessionCookie = "lisek_session"

    let base: URL

    /// The panel itself, for servers without tickets: the page asks to sign in.
    var signInPage: URL { ApiClient.join(base, "admin") ?? base }

    /// Whether `url` belongs to this server; anything else opens in the browser.
    func owns(_ url: URL) -> Bool {
        url.scheme?.lowercased() == base.scheme?.lowercased()
            && url.host?.lowercased() == base.host?.lowercased()
            && Self.port(url) == Self.port(base)
    }

    private static func port(_ url: URL) -> Int? {
        url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80)
    }
}

extension ApiClient {
    /// The panel's page, already signed in, once. Throws `ApiError`; an older server answers 404.
    func panelPage(inApp: Bool) async throws -> URL {
        guard let base = session?.baseURL else { throw ApiError(status: 401, code: "missing_token") }
        let body = try encode(PanelTicketRequest(inApp: inApp))
        let ticket: PanelTicket = try decode(try await send("POST", "api/admin/panel-ticket", body: body))
        guard let page = Self.join(base, ticket.path) else { throw ApiError(status: 0, code: "bad_url") }
        return page
    }

    /// Ends the session `token` of a closed panel; the app's own session goes on.
    func endPanelSession(_ base: URL, token: String) async {
        let headers = ["Authorization": authorization(token)]
        _ = try? await send("POST", "api/auth/logout", body: Data("{}".utf8), base: base, authed: false, headers: headers)
    }
}
