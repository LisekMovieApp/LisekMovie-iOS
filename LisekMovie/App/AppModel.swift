import Foundation
import UIKit

extension Notification.Name {
    /// Posted when the player closes: screens reload positions and watched marks.
    static let lisekPlaybackEnded = Notification.Name("lisekPlaybackEnded")
}

/// The tabs of the main screen.
enum MainTab: Hashable {
    case home, libraries, search, downloads, settings
}

/// App state: saved servers, the signed-in session and the interface language.
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var servers: [ServerEntry] = []
    /// The signed-in session. Its token may be older than the one in `api.session`,
    /// which is replaced when the session is renewed.
    @Published private(set) var session: Session?
    @Published private(set) var user: User?
    /// `pl` or `en`; the root view is rebuilt when it changes.
    @Published private(set) var language: String = "pl"
    /// A message shown in an alert (session expired, playback failed, ...).
    @Published var alert: String?
    /// The tab of the main screen.
    @Published var tab = MainTab.home
    /// Bumped to build the main screen again, with fresh data.
    @Published private(set) var rebuilt = 0

    let api: ApiClient
    let music: MusicPlayer
    let book: BookPlayer
    private(set) lazy var remote = RemoteControl(self)

    /// `given`: a test's client.
    init(api given: ApiClient? = nil) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        api = given ?? ApiClient(info: ClientInfo(
            client: "LisekMovie iOS",
            device: UIDevice.current.model,
            deviceId: Self.deviceId(),
            version: version
        ))
        music = MusicPlayer(api: api)
        book = BookPlayer(api: api)
        servers = ServerStore.load()
        let saved = UserDefaults.standard.string(forKey: "ui_language")
        setLanguage(saved ?? L.deviceLanguage, remember: false)
        session = api.session
        Downloads.shared.app = self
        api.onUnauthorized = { [weak self] in self?.sessionExpired() }
    }

    /// A random id kept for this install (the server lists sessions per device).
    private static func deviceId() -> String {
        if let id = UserDefaults.standard.string(forKey: "device_id") { return id }
        let id = UUID().uuidString.lowercased()
        UserDefaults.standard.set(id, forKey: "device_id")
        return id
    }

    var sortedServers: [ServerEntry] { servers.sorted { $0.lastUsedAt > $1.lastUsedAt } }

    // MARK: Language

    func setLanguage(_ code: String, remember: Bool = true) {
        L.use(code)
        language = L.language
        if remember { UserDefaults.standard.set(language, forKey: "ui_language") }
    }

    /// Picked in Settings: saved on the phone and in the account (like the web panel).
    func chooseLanguage(_ code: String) {
        setLanguage(code)
        guard session != nil else { return }
        Task { try? await api.setLanguage(code) }
    }

    // MARK: Account

    private var access: (session: String, mayDownload: Bool)?

    /// Whether this account may save films on the phone.
    func canDownload() async -> Bool {
        guard let s = session else { return false }
        let key = s.server.id + "|" + s.username
        if let access, access.session == key { return access.mayDownload }
        guard let answer = try? await api.access() else { return false }
        access = (key, answer.canDownload ?? false)
        return answer.canDownload ?? false
    }

    // MARK: File marks

    /// Which titles are missing from the server's disk or were replaced lately.
    @Published private(set) var fileMarks = FileMarks()
    private var marksAsked: (server: String, at: Date)?

    /// Asks for the marks again when they are older than five minutes.
    func refreshFileMarks() {
        guard let server = session?.server.id else { return }
        if let asked = marksAsked, asked.server == server, Date().timeIntervalSince(asked.at) < 5 * 60 { return }
        if marksAsked?.server != server { fileMarks = FileMarks() }
        marksAsked = (server, Date())
        Task {
            guard let flags = try? await api.fileFlags(), session?.server.id == server else { return }
            let marks = FileMarks(flags)
            if marks != fileMarks { fileMarks = marks }
        }
    }

    // MARK: Main screen

    /// The start page, whatever was open.
    func goHome() {
        tab = .home
        rebuilt += 1
    }

    /// The same tab again with fresh data.
    func reload() { rebuilt += 1 }

    // MARK: Servers

    /// Checks the address and saves the server; throws a message for the user.
    /// Without a port in the address it also tries the default port 8096.
    func addServer(address: String, name: String) async throws -> ServerEntry {
        let candidates = Addresses.candidates(address)
        guard !candidates.isEmpty else { throw UserMessage(L.t("error_invalid_address")) }
        guard candidates.allSatisfy(Addresses.cleartextAllowed) else { throw UserMessage(L.t("error_https_required")) }
        var found: (URL, Health)?
        var reachedSomething = false
        for candidate in candidates {
            do {
                let health = try await api.health(candidate)
                reachedSomething = true
                if health.service == "lisek-server" { found = (candidate, health); break }
            } catch let e as ApiError {
                if e.status != 0 { reachedSomething = true }
            } catch {}
        }
        guard let (url, health) = found else {
            throw UserMessage(reachedSomething ? L.t("error_not_lisek") : L.t("error_connect"))
        }
        if let status = try? await api.status(url), status.setupRequired == true || status.databaseConnected == false {
            throw UserMessage(L.t("error_server_not_ready"))
        }
        let key = Addresses.key(url)
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        var entry = servers.first { $0.id == key } ?? ServerEntry(id: key, name: "", url: key)
        entry.name = trimmed.isEmpty ? (url.host ?? key) : trimmed
        entry.version = health.version
        upsert(entry)
        return entry
    }

    func deleteServer(_ server: ServerEntry) {
        if session?.server.id == server.id { session = nil; api.session = nil }
        ServerStore.setTokens(nil, for: server.id)
        Downloads.shared.removeServer(server.id)
        servers.removeAll { $0.id == server.id }
        ServerStore.save(servers)
    }

    func hasToken(_ server: ServerEntry) -> Bool { ServerStore.tokens(for: server.id) != nil }

    private func upsert(_ entry: ServerEntry) {
        if let i = servers.firstIndex(where: { $0.id == entry.id }) { servers[i] = entry } else { servers.append(entry) }
        ServerStore.save(servers)
    }

    // MARK: Session

    /// Opens a server that still has a saved session. False when it needs a login.
    func open(_ server: ServerEntry) -> Bool {
        guard let token = ServerStore.tokens(for: server.id)?.access, let base = server.baseURL else { return false }
        begin(Session(server: server, baseURL: base, token: token, username: server.username ?? ""))
        Task { await loadUser() }
        return true
    }

    /// Signs in with a password; throws a message for the user. Not nil: a session
    /// that must set a new password first (`changePassword`).
    func login(_ server: ServerEntry, username: String, password: String) async throws -> Session? {
        guard let base = server.baseURL else { throw UserMessage(L.t("error_invalid_address")) }
        do {
            return signedIn(server, try await api.login(base, username: username, password: password), username: username)
        } catch let e as ApiError {
            throw Self.loginProblem(e)
        }
    }

    /// Opens the session that `response` started, unless it may only change the
    /// password: then it is returned.
    func signedIn(_ server: ServerEntry, _ response: LoginResponse, username: String) -> Session? {
        guard let base = server.baseURL else { return nil }
        var entry = server
        entry.username = response.user?.username ?? username
        let started = Session(server: entry, baseURL: base, token: response.token, username: entry.username ?? username)
        if response.user?.mustChangePassword == true { return started }
        ServerStore.setTokens(SessionTokens(access: response.token, refresh: response.refreshToken), for: server.id)
        Task { await api.expires(response.token, in: response.expiresIn) }
        begin(started)
        if let user = response.user { apply(user) }
        return nil
    }

    /// Sets a new password: of the signed-in account, or of a `restricted` session, which
    /// becomes the signed-in one. Throws a message for the user.
    func changePassword(current: String?, new: String, restricted: Session? = nil) async throws {
        do {
            let response = try await api.changePassword(current: current, new: new, restricted: restricted)
            if let restricted {
                if signedIn(restricted.server, response, username: restricted.username) != nil {
                    throw UserMessage(L.t("error_generic"))
                }
            } else if var renewed = api.session {
                // The server replaced the session: keep the new tokens.
                ServerStore.setTokens(SessionTokens(access: response.token, refresh: response.refreshToken), for: renewed.server.id)
                await api.expires(response.token, in: response.expiresIn)
                renewed.token = response.token
                api.session = renewed
            }
        } catch let e as ApiError {
            switch e.code {
            case "incorrect_current_password"?: throw UserMessage(L.t("password_wrong_current"))
            case "password_must_differ"?: throw UserMessage(L.t("password_must_differ"))
            case "invalid_password"?: throw UserMessage(L.t("password_too_short"))
            default: throw UserMessage(e)
            }
        }
    }

    static func loginProblem(_ e: ApiError) -> UserMessage {
        let limited = e.status == 429 || e.code == "account_locked"
        return limited ? UserMessage(e) : UserMessage(loginMessage(e))
    }

    private static func loginMessage(_ e: ApiError) -> String {
        switch (e.status, e.code) {
        case (0, _): return e.userMessage
        case (401, _): return L.t("error_invalid_credentials")
        case (503, _): return L.t("error_server_not_ready")
        case (_, "decode"?): return L.t("error_not_lisek")
        default: return L.t("error_generic")
        }
    }

    private func begin(_ s: Session) {
        var entry = s.server
        entry.lastUsedAt = Date().timeIntervalSince1970
        upsert(entry)
        var started = s
        started.server = entry
        api.session = started
        session = started
        Downloads.shared.refresh()
    }

    private func loadUser() async {
        if let user = try? await api.me() { apply(user) }
    }

    /// The account's language wins over the phone's, unless picked in the app.
    private func apply(_ user: User) {
        self.user = user
        if UserDefaults.standard.string(forKey: "ui_language") == nil, let lang = user.uiLanguage, lang == "pl" || lang == "en" {
            setLanguage(lang, remember: false)
        }
    }

    /// Back to the server list; the session stays saved.
    func switchServer() {
        music.stop()
        book.stop()
        session = nil
        user = nil
        api.session = nil
    }

    func logout() async {
        guard let s = session else { return }
        // The place in a book is saved while the session still works.
        music.stop()
        book.stop()
        await api.logout()
        ServerStore.setTokens(nil, for: s.server.id)
        switchServer()
    }

    private func sessionExpired() {
        guard let s = session else { return }
        ServerStore.setTokens(nil, for: s.server.id)
        switchServer()
        alert = L.t("session_expired")
    }
}
