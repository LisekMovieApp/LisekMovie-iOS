import Foundation

/// Error of one API call. `status` is the HTTP status, or 0 when the server could
/// not be reached. `code` is the server's `error_code` when it sent one.
struct ApiError: Error {
    var status: Int
    var code: String?
    var detail: String?
    /// Why the server could not be reached (status 0).
    var problem: ConnectionProblem?

    var isUnauthorized: Bool { status == 401 }

    static func unreachable(_ error: Error) -> ApiError {
        ApiError(status: 0, code: "connect", detail: error.localizedDescription, problem: ConnectionProblem(error))
    }

    /// Worth trying again later: no connection, a restarting or busy server.
    var isTemporary: Bool {
        (status == 0 && code == "connect") || status == 429 || (500...599).contains(status)
    }

    /// Text for the user that says where to look.
    var userMessage: String {
        switch (status, code) {
        case (0, _):
            switch problem {
            case .noNetwork?: return L.t("error_no_network")
            case .nameNotFound?: return L.t("error_name_not_found")
            case .refused?: return L.t("error_server_stopped")
            case .noAnswer?: return L.t("error_no_answer")
            case nil: return L.t("error_connect")
            }
        case (_, "transcode_capacity_reached"?): return L.t("error_server_busy")
        case (429, _): return L.t("error_too_many_attempts")
        case (503, _): return L.t("error_server_not_ready")
        case (500...599, _): return L.t("error_server_failure")
        default: return L.t("error_generic")
        }
    }
}

/// Why the server could not be reached, told apart so the user knows where to look.
enum ConnectionProblem {
    /// This phone has no network.
    case noNetwork
    /// The server's name cannot be found (DNS).
    case nameNotFound
    /// The computer answers but LisekMovie does not listen: stopped or starting.
    case refused
    /// Nothing answers: the server is off, or WireGuard is not connected.
    case noAnswer

    init?(_ error: Error) {
        guard let e = error as? URLError else { return nil }
        switch e.code {
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff: self = .noNetwork
        case .cannotFindHost, .dnsLookupFailed: self = .nameNotFound
        case .cannotConnectToHost: self = .refused
        case .timedOut, .networkConnectionLost: self = .noAnswer
        default: return nil
        }
    }
}

/// The last failed request, so a screen that only knows "it failed" can say why.
final class LastFailure {
    static let shared = LastFailure()
    private let lock = NSLock()
    private var value: ApiError?

    var error: ApiError? {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
}

/// Who this client is, sent at login and in every Authorization header.
struct ClientInfo {
    var client: String
    var device: String
    var deviceId: String
    var version: String
}

/// A signed-in session on one server.
struct Session: Equatable {
    var server: ServerEntry
    var baseURL: URL
    var token: String
    var username: String
}

/// Minimal LisekMovie API client (see LisekMovie-Desktop docs/SERVER_API.md).
///
/// The session token goes only in the `Authorization` header, never in a URL.
/// Media streams use the item-scoped `?ticket=` the server puts in `stream_url`.
final class ApiClient {
    let info: ClientInfo
    let urlSession: URLSession
    /// The current session; set by AppModel on the main thread.
    var session: Session? {
        didSet {
            if oldValue != session { artworkCache = ImageCache() }
        }
    }
    private(set) var artworkCache = ImageCache()
    /// Called (on the main thread) when a signed-in call answers 401.
    var onUnauthorized: (@MainActor () -> Void)?

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }()

    init(info: ClientInfo) {
        self.info = info
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.waitsForConnectivity = false
        urlSession = URLSession(configuration: config)
    }

    // MARK: Public endpoints

    /// `GET /api/health` on `base`: is this a LisekMovie server?
    func health(_ base: URL) async throws -> Health {
        try decode(try await send("GET", "api/health", base: base, authed: false))
    }

    /// `GET /api/status` on `base`: setup done and database up?
    func status(_ base: URL) async throws -> ServerStatus {
        try decode(try await send("GET", "api/status", base: base, authed: false))
    }

    /// `POST /api/auth/login`. The password is sent once and never stored.
    func login(_ base: URL, username: String, password: String) async throws -> LoginResponse {
        let body = LoginRequest(
            username: username.trimmingCharacters(in: .whitespaces),
            password: password,
            client: info.client,
            device: info.device,
            deviceId: info.deviceId,
            clientVersion: info.version
        )
        return try decode(try await send("POST", "api/auth/login", body: encode(body), base: base, authed: false))
    }

    // MARK: Signed-in endpoints

    func logout() async {
        _ = try? await send("POST", "api/auth/logout", body: Data("{}".utf8))
    }

    func me() async throws -> User { try await get("api/auth/me") }

    /// `PUT /api/users/me/language`: the account's interface language (`pl` or `en`).
    func setLanguage(_ language: String) async throws {
        _ = try await send("PUT", "api/users/me/language", body: encode(LanguageRequest(uiLanguage: language)))
    }

    func home() async throws -> HomeFeed { try await get("api/home") }
    func watchList() async throws -> [WatchState] { try await get("api/me/list") }
    func libraries() async throws -> [Library] { try await get("api/libraries") }

    func libraryItems(_ libraryId: String, page: Int, pageSize: Int, sort: LibrarySort, query: String?) async throws -> LibraryPage {
        var path = "api/libraries/\(seg(libraryId))/items?page=\(page)&page_size=\(pageSize)&sort=\(sort.rawValue)"
        if let q = query?.trimmingCharacters(in: .whitespaces), !q.isEmpty { path += "&q=\(seg(q))" }
        return try await get(path)
    }

    func mediaItem(_ id: String) async throws -> MediaItem { try await get("api/media/\(seg(id))") }
    func itemDetails(_ id: String) async throws -> ItemDetails { try await get("api/media/\(seg(id))/details") }
    func itemState(_ id: String) async throws -> ItemFlags { try await get("api/media/\(seg(id))/state") }

    /// Watched / favourite of one item for this account (the server answers 204).
    func setState(_ id: String, _ flags: FlagsRequest) async throws {
        _ = try await send("PUT", "api/media/\(seg(id))/state", body: encode(flags))
    }

    func seasonCards(_ seriesId: String) async throws -> [SeasonCard] {
        let r: SeasonCardsResponse = try await get("api/media/\(seg(seriesId))/season-cards")
        return r.items ?? []
    }

    func season(_ seriesId: String, _ season: Int) async throws -> SeasonPage {
        try await get("api/media/\(seg(seriesId))/seasons/\(season)/episodes")
    }

    func watchState(of id: String) async throws -> WatchState? {
        try await watchList().first { $0.id == id }
    }

    /// `GET /api/search`: `query` is 2 to 100 characters.
    func search(_ query: String, limit: Int = 20) async throws -> SearchResults {
        try await get("api/search?q=\(seg(query.trimmingCharacters(in: .whitespaces)))&limit=\(limit)")
    }

    func startPlayback(_ itemId: String, _ request: StartRequest) async throws -> StartResponse {
        try decode(try await send("POST", "api/media/\(seg(itemId))/playback", body: encode(request)))
    }

    func reportProgress(_ progress: PlaybackProgress) async throws -> ProgressAck {
        try decode(try await send("POST", "api/telemetry/playback-progress", body: encode(progress)))
    }

    func nextEpisode(_ itemId: String) async throws -> NextEpisode? {
        do {
            let next: NextEpisode? = try await get("api/media/\(seg(itemId))/next")
            guard let id = next?.id, !id.isEmpty else { return nil }
            return next
        } catch let e as ApiError where e.status == 404 {
            return nil
        }
    }

    // MARK: URLs

    /// Absolute URL of a server-relative path (`poster_url`, `stream_url`, ...).
    func absolute(_ path: String?) -> URL? {
        guard let path, !path.isEmpty, let base = session?.baseURL else { return nil }
        if path.hasPrefix("http://") || path.hasPrefix("https://") { return URL(string: path) }
        return Self.join(base, path)
    }

    /// The `Authorization` header value of the current session, or nil when signed out.
    var authorization: String? {
        guard let token = session?.token else { return nil }
        return "LisekMovie Client=\"\(safe(info.client))\", Device=\"\(safe(info.device))\", " +
            "DeviceId=\"\(safe(info.deviceId))\", Version=\"\(safe(info.version))\", Token=\"\(token)\""
    }

    // MARK: Bug reports

    /// The server's feature flags from `/api/client/hello`; empty for servers without it.
    func features() async -> [String] {
        guard let base = session?.baseURL else { return [] }
        guard let data = try? await send("GET", "api/client/hello", base: base, authed: false),
              let hello = try? Self.decoder.decode(ClientHello.self, from: data),
              hello.product == "lisek-server" else { return [] }
        return hello.features ?? []
    }

    /// `POST /api/reports` (feature `bug_reports`): a bug report with an optional JPEG picture.
    func sendBugReport(_ report: BugReportRequest, picture: Data?) async throws -> BugReportCreated {
        let boundary = "lisek-report-\(UUID().uuidString)"
        var body = Data()
        func add(_ text: String) { body.append(Data(text.utf8)) }
        add("--\(boundary)\r\n")
        add("Content-Disposition: form-data; name=\"report\"\r\nContent-Type: application/json\r\n\r\n")
        body.append(try encode(report))
        add("\r\n")
        if let picture {
            add("--\(boundary)\r\n")
            add("Content-Disposition: form-data; name=\"screenshot\"; filename=\"screenshot.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n")
            body.append(picture)
            add("\r\n")
        }
        add("--\(boundary)--\r\n")
        return try decode(try await send("POST", "api/reports", body: body, contentType: "multipart/form-data; boundary=\(boundary)"))
    }

    // MARK: Plumbing

    private func get<T: Decodable>(_ path: String) async throws -> T {
        try decode(try await send("GET", path))
    }

    private func send(
        _ method: String,
        _ path: String,
        body: Data? = nil,
        base: URL? = nil,
        authed: Bool = true,
        contentType: String = "application/json"
    ) async throws -> Data {
        guard let root = base ?? session?.baseURL else { throw ApiError(status: 401, code: "missing_token") }
        guard let url = Self.join(root, path) else { throw ApiError(status: 0, code: "bad_url") }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        if authed {
            guard let auth = authorization else { throw ApiError(status: 401, code: "missing_token") }
            request.setValue(auth, forHTTPHeaderField: "Authorization")
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch {
            let failure = ApiError.unreachable(error)
            LastFailure.shared.error = failure
            throw failure
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            // Status first, error_code second; the body may be empty or not JSON.
            let code = (try? Self.decoder.decode(ErrorBody.self, from: data))?.errorCode
            if authed && status == 401 {
                let handler = onUnauthorized
                await MainActor.run { handler?() }
            }
            let failure = ApiError(status: status, code: code)
            LastFailure.shared.error = failure
            throw failure
        }
        return data
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        let input = data.isEmpty ? Data("null".utf8) : data
        do {
            return try Self.decoder.decode(T.self, from: input)
        } catch {
            // HTML instead of JSON: usually not a LisekMovie server or a wrong path.
            throw ApiError(status: 200, code: "decode", detail: String(describing: error))
        }
    }

    private func encode<T: Encodable>(_ value: T) throws -> Data {
        try Self.encoder.encode(value)
    }

    /// `{base}/{path}`, where `path` may carry a query and may start with `/`.
    static func join(_ base: URL, _ path: String) -> URL? {
        var root = base.absoluteString
        while root.hasSuffix("/") { root.removeLast() }
        var rel = Substring(path)
        while rel.hasPrefix("/") { rel = rel.dropFirst() }
        return URL(string: root + "/" + rel)
    }

    private static let segmentAllowed: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~")
        return set
    }()

    /// One path segment or query value, percent-encoded.
    private func seg(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: Self.segmentAllowed) ?? value
    }

    private func safe(_ value: String) -> String {
        var out = String.UnicodeScalarView()
        for s in value.unicodeScalars where (s.value >= 0x21 && s.value <= 0x7E) || s.value == 0x20 {
            if s != "\"" && s != "\\" && s != "," { out.append(s) }
        }
        return String(out)
    }
}
