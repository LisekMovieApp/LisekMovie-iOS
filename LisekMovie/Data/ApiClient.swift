import Foundation

/// Error of one API call. `status` is the HTTP status, or 0 when the server could
/// not be reached. `code` is the server's `error_code` when it sent one.
struct ApiError: Error {
    var status: Int
    var code: String?
    var detail: String?
    /// Why the server could not be reached (status 0).
    var problem: ConnectionProblem?
    /// Seconds to wait before the next try, when the server said so (429).
    var retryAfter: Int?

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
        case (_, "transcode_limit_exceeded"?): return L.t("error_transcode_limit")
        case (_, "media_file_unavailable"?): return L.t("error_file_unavailable")
        case (_, "password_change_required"?): return L.t("password_change_required")
        case (429, _), (_, "account_locked"?): return limitMessage
        case (503, _): return L.t("error_server_not_ready")
        case (500...599, _): return L.t("error_server_failure")
        default: return L.t("error_generic")
        }
    }

    /// Too many attempts: with the time to wait, when the server gave it.
    var limitMessage: String {
        guard let retryAfter else { return L.t("error_too_many_attempts") }
        return L.f("error_too_many_attempts_wait", Self.waitText(retryAfter))
    }

    /// `45 s`, or minutes and seconds: `14:37`.
    static func waitText(_ seconds: Int) -> String {
        seconds < 60 ? "\(seconds) s" : String(format: "%d:%02d", seconds / 60, seconds % 60)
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
/// An expired session is renewed (`SessionRenewer`) and the call is sent once more.
final class ApiClient {
    let info: ClientInfo
    let urlSession: URLSession
    /// The current session; set by AppModel on the main thread.
    var session: Session? {
        didSet {
            // A renewed session is the same account: its pictures stay.
            var renewed = oldValue
            if let token = session?.token { renewed?.token = token }
            if renewed != session { artworkCache = ImageCache() }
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

    private let renewer: SessionRenewer
    private let hellos = HelloCache()

    init(
        info: ClientInfo,
        configuration: URLSessionConfiguration = .default,
        keeper: TokenKeeper = KeychainTokens(),
        clock: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        self.info = info
        let config = configuration
        config.timeoutIntervalForRequest = 20
        config.waitsForConnectivity = false
        let connections = URLSession(configuration: config)
        urlSession = connections
        renewer = SessionRenewer(keeper: keeper, clock: clock) { refreshToken, base in
            guard let url = Self.join(base, "api/auth/refresh") else { throw ApiError(status: 0, code: "bad_url") }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try Self.encoder.encode(RefreshRequest(refreshToken: refreshToken))
            let (data, response) = try await Self.load(request, connections)
            guard (200..<300).contains(response.statusCode) else { throw Self.refusal(data, response) }
            return try Self.decode(data)
        }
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

    /// `POST /api/auth/device/start`: a short code the user approves on another
    /// device (`/link` in the web panel). An older server answers 404.
    func startDeviceCode(_ base: URL) async throws -> DeviceCodeStart {
        let body = DeviceCodeStartRequest(client: info.client, device: info.device, deviceId: info.deviceId, clientVersion: info.version)
        return try decode(try await send("POST", "api/auth/device/start", body: encode(body), base: base, authed: false))
    }

    /// `POST /api/auth/device/token`: one poll. Call it every `interval` seconds
    /// (plus 5 after `slowDown`).
    func pollDeviceCode(_ base: URL, _ deviceCode: String) async throws -> DevicePoll {
        do {
            let body = try encode(DeviceCodeTokenRequest(deviceCode: deviceCode))
            return .approved(try decode(try await send("POST", "api/auth/device/token", body: body, base: base, authed: false)))
        } catch let e as ApiError where e.status == 400 || e.status == 422 {
            switch e.code {
            case "authorization_pending": return .pending
            case "slow_down": return .slowDown
            case "access_denied": return .denied
            default: return .expired
            }
        }
    }

    /// `GET /api/client/hello` on `base`. Older servers answer 404 or the web panel's page.
    func hello(_ base: URL, timeout: TimeInterval? = nil) async throws -> ClientHello {
        try decode(try await send("GET", "api/client/hello", base: base, authed: false, timeout: timeout))
    }

    /// What the active server says about itself, asked once; nil for servers without it.
    func hello() async -> ClientHello? {
        guard let base = session?.baseURL else { return nil }
        return await hellos.hello(base) { [weak self] in try? await self?.hello(base) }
    }

    /// Whether the active server announces `feature`.
    func has(_ feature: String) async -> Bool { await hello()?.has(feature) == true }

    /// A WebSocket to the server; `hello` is its first frame.
    func socket(_ url: URL, hello: String) -> TextConnection { TextSocket(urlSession, url, hello: hello) }

    // MARK: Signed-in endpoints

    func logout() async {
        _ = try? await send("POST", "api/auth/logout", body: Data("{}".utf8))
    }

    func me() async throws -> User { try await get("api/auth/me") }

    /// `POST /api/auth/password`. The server ends the old session and answers with a new one.
    /// `restricted` names a session that is not the current one: a login that must change
    /// its temporary password first.
    func changePassword(current: String?, new: String, restricted: Session? = nil) async throws -> LoginResponse {
        let body = try encode(PasswordRequest(currentPassword: current, newPassword: new))
        guard let restricted else { return try decode(try await send("POST", "api/auth/password", body: body)) }
        let headers = ["Authorization": authorization(restricted.token)]
        return try decode(try await send("POST", "api/auth/password", body: body, base: restricted.baseURL, authed: false, headers: headers))
    }

    /// The access token of the session lives for `seconds` from now.
    func expires(_ token: String, in seconds: Int?) async {
        await renewer.expires(token, in: seconds)
    }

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

    /// Seek-bar previews; nil when the server has none for this video.
    func trickplay(_ itemId: String) async throws -> TrickplayManifest? {
        do {
            return try await get("api/media/\(seg(itemId))/trickplay")
        } catch let e as ApiError where e.status == 404 {
            return nil
        }
    }

    // MARK: Downloads

    func access() async throws -> MyAccess { try await get("api/me/access") }

    func downloadTicket(_ itemId: String) async throws -> DownloadTicket {
        try decode(try await send("POST", "api/media/\(seg(itemId))/download-ticket", body: Data("{}".utf8)))
    }

    // MARK: URLs

    /// Absolute URL of a server-relative path (`poster_url`, `stream_url`, ...).
    func absolute(_ path: String?) -> URL? {
        guard let path, !path.isEmpty, let base = session?.baseURL else { return nil }
        if path.hasPrefix("http://") || path.hasPrefix("https://") { return URL(string: path) }
        return Self.join(base, path)
    }

    func authorization(_ token: String) -> String {
        "LisekMovie Client=\"\(safe(info.client))\", Device=\"\(safe(info.device))\", " +
            "DeviceId=\"\(safe(info.deviceId))\", Version=\"\(safe(info.version))\", Token=\"\(token)\""
    }

    // MARK: Bug reports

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

    func get<T: Decodable>(_ path: String) async throws -> T {
        try decode(try await send("GET", path))
    }

    func send(
        _ method: String,
        _ path: String,
        body: Data? = nil,
        base: URL? = nil,
        authed: Bool = true,
        contentType: String = "application/json",
        headers: [String: String] = [:],
        timeout: TimeInterval? = nil
    ) async throws -> Data {
        guard let root = base ?? session?.baseURL else { throw ApiError(status: 401, code: "missing_token") }
        guard let url = Self.join(root, path) else { throw ApiError(status: 0, code: "bad_url") }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let timeout { request.timeoutInterval = timeout }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if let body {
            request.httpBody = body
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await authed ? signed(request) : Self.load(request, urlSession)
        } catch {
            let failure = error as? ApiError ?? .unreachable(error)
            LastFailure.shared.error = failure
            throw failure
        }
        guard (200..<300).contains(response.statusCode) else {
            if authed && response.statusCode == 401 {
                let handler = onUnauthorized
                await MainActor.run { handler?() }
            }
            let failure = Self.refusal(data, response)
            LastFailure.shared.error = failure
            throw failure
        }
        return data
    }

    /// The answer to `request` sent with the session header. When the server refuses
    /// the token as expired, renews the session and sends the request once more.
    /// Throws `ApiError` when there is no answer.
    func signed(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard var current = session else { throw ApiError(status: 401, code: "missing_token") }
        func send(_ token: String) async throws -> (Data, HTTPURLResponse) {
            var request = request
            request.setValue(authorization(token), forHTTPHeaderField: "Authorization")
            return try await Self.load(request, urlSession)
        }
        // Not renewed: the token may still do, and a refusal is handled below.
        if await renewer.endsSoon(current.token), case .renewed(let token) = await renew(current) { current.token = token }
        let first = try await send(current.token)
        // Other 401 answers (a wrong password) are not about the token.
        guard first.1.statusCode == 401, Self.refusal(first.0, first.1).code == "invalid_token" else { return first }
        switch await renew(current) {
        case .renewed(let token): return try await send(token)
        case .failed(let error): throw error
        case .refused: return first
        }
    }

    /// Whether the session's token is about to expire.
    func endsSoon() async -> Bool {
        guard let token = session?.token else { return false }
        return await renewer.endsSoon(token)
    }

    /// Renews the session; the current one goes on with the new token.
    private func renew(_ old: Session) async -> SessionRenewer.Outcome {
        let outcome = await renewer.renew(old)
        if case .renewed(let token) = outcome {
            await MainActor.run {
                if session?.server.id == old.server.id, session?.token == old.token { session?.token = token }
            }
        }
        return outcome
    }

    /// A picture of the signed-in server, or nil. Other servers never get the session header.
    func picture(_ url: URL) async -> Data? {
        let base = session?.baseURL
        let own = url.host == base?.host && url.port == base?.port && url.scheme == base?.scheme
        let request = URLRequest(url: url)
        guard let (data, response) = try? await own ? signed(request) : Self.load(request, urlSession),
              (200..<300).contains(response.statusCode) else { return nil }
        return data
    }

    private static func load(_ request: URLRequest, _ connections: URLSession) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await connections.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            return (data, http)
        } catch {
            throw ApiError.unreachable(error)
        }
    }

    /// Status first, `error_code` second; the body may be empty or not JSON.
    private static func refusal(_ data: Data, _ response: HTTPURLResponse) -> ApiError {
        let body = try? decoder.decode(ErrorBody.self, from: data)
        let header = response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)
        let wait = (header ?? body?.retryAfter).flatMap { Int(exactly: $0.rounded(.up)) }
        return ApiError(status: response.statusCode, code: body?.errorCode, retryAfter: wait.flatMap { $0 > 0 ? $0 : nil })
    }

    func decode<T: Decodable>(_ data: Data) throws -> T { try Self.decode(data) }

    private static func decode<T: Decodable>(_ data: Data) throws -> T {
        let input = data.isEmpty ? Data("null".utf8) : data
        do {
            return try decoder.decode(T.self, from: input)
        } catch {
            // HTML instead of JSON: usually not a LisekMovie server or a wrong path.
            throw ApiError(status: 200, code: "decode", detail: String(describing: error))
        }
    }

    func encode<T: Encodable>(_ value: T) throws -> Data {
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
    func seg(_ value: String) -> String {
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
