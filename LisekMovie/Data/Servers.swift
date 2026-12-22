import Foundation
import Security

/// A saved server. Its identity is the normalized address, as in the other clients.
struct ServerEntry: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var url: String
    var version: String?
    var username: String?
    var lastUsedAt: Double = 0

    var baseURL: URL? { URL(string: url) }
}

enum Addresses {
    /// Normalizes what the user typed: adds `http://` when there is no scheme, drops a
    /// trailing slash, keeps a port and a base path (`/lisek`). Nil when not a valid http(s) URL.
    static func normalize(_ input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "http://" + text }
        guard var parts = URLComponents(string: text),
              let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = parts.host, !host.isEmpty else { return nil }
        parts.scheme = scheme
        parts.query = nil
        parts.fragment = nil
        parts.user = nil
        parts.password = nil
        return parts.url
    }

    /// LisekMovie server's default port.
    static let defaultPort = 8096

    /// Addresses to try, in order, for what the user typed. A port the user typed is used
    /// exactly. Without a port: plain http tries the default port 8096 first, then the
    /// scheme's own port (80); https tries 443 first (reverse proxy), then 8096.
    static func candidates(_ input: String) -> [URL] {
        guard let url = normalize(input) else { return [] }
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.port == nil else { return [url] }
        var withDefault = parts
        withDefault.port = defaultPort
        guard let alt = withDefault.url else { return [url] }
        return url.scheme == "https" ? [url, alt] : [alt, url]
    }

    /// The stored form of an address: no trailing slash.
    static func key(_ url: URL) -> String {
        var s = url.absoluteString
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    /// Plain `http://` is allowed only for addresses on a local or private network
    /// (LAN, VPN such as WireGuard or Tailscale, `.local` names). Public addresses
    /// must use HTTPS. See docs/ADR-002-network-security.md.
    static func cleartextAllowed(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" || isLocalHost(url.host ?? "")
    }

    static func isLocalHost(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if h == "localhost" || (!h.contains(".") && !h.contains(":")) { return true } // single-label LAN name
        for suffix in [".local", ".lan", ".home.arpa", ".internal"] where h.hasSuffix(suffix) { return true }
        if h.contains(":") { // IPv6 literal
            return h == "::1" || h.hasPrefix("fc") || h.hasPrefix("fd") ||
                h.hasPrefix("fe8") || h.hasPrefix("fe9") || h.hasPrefix("fea") || h.hasPrefix("feb")
        }
        let parts = h.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, h.split(separator: ".").count == 4, parts.allSatisfy({ (0...255).contains($0) }) else { return false }
        let a = parts[0], b = parts[1]
        return a == 10 || a == 127 ||
            (a == 172 && (16...31).contains(b)) ||
            (a == 192 && b == 168) ||
            (a == 169 && b == 254) ||
            (a == 100 && (64...127).contains(b)) // CGNAT range, used by Tailscale
    }
}

/// Saved servers (UserDefaults) and their session tokens (Keychain).
enum ServerStore {
    private static let key = "servers"

    static func load() -> [ServerEntry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([ServerEntry].self, from: data) else { return [] }
        return list
    }

    static func save(_ servers: [ServerEntry]) {
        if let data = try? JSONEncoder().encode(servers) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func tokens(for serverId: String) -> SessionTokens? {
        guard let access = Keychain.read(serverId) else { return nil }
        return SessionTokens(access: access, refresh: Keychain.read(refreshAccount(serverId)))
    }

    static func setTokens(_ tokens: SessionTokens?, for serverId: String) {
        // The refresh token first: should the app die in between, the old access
        // token is refused and the new refresh token renews the session.
        if let refresh = tokens?.refresh {
            Keychain.write(refresh, for: refreshAccount(serverId))
        } else {
            Keychain.delete(refreshAccount(serverId))
        }
        if let access = tokens?.access { Keychain.write(access, for: serverId) } else { Keychain.delete(serverId) }
    }

    /// Server ids are addresses without a query, so this never names another server.
    private static func refreshAccount(_ serverId: String) -> String { serverId + "?refresh" }
}

/// Session tokens in the Keychain, readable only while the phone is unlocked once.
enum Keychain {
    private static let service = "com.lisekmovie.ios.session"

    private static func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func read(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String, for account: String) {
        delete(account)
        var q = query(account)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    static func delete(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}
