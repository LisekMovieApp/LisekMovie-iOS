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

    static func token(for serverId: String) -> String? { Keychain.read(serverId) }
    static func setToken(_ token: String?, for serverId: String) {
        if let token { Keychain.write(token, for: serverId) } else { Keychain.delete(serverId) }
    }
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
