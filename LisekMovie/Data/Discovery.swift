import Foundation

/// An announcement of a server on the local network (`_lisek._tcp`, mDNS), before anything
/// was asked of the server. Anyone on the network can announce anything, so it is only a
/// hint: addresses outside the local network are dropped, names are cleaned, and the
/// address has to answer as the announced server (see `check`).
struct Announcement {
    var serverId: String?
    var name: String
    /// Where the server may be reached, IPv4 first.
    var addresses: [URL]

    private static let nameLength = 60
    private static let maxAddresses = 6

    /// Reads an announcement: the instance name, the addresses and port it resolved to, and
    /// its TXT record. Nil when no address in it can be used.
    static func read(instance: String?, ips: [String], port: Int, txt: [String: String]) -> Announcement? {
        guard (1...65535).contains(port) else { return nil }
        // Absent on servers that do not say.
        let scheme = txt["scheme"] ?? "http"
        guard scheme == "http" || scheme == "https" else { return nil }
        // The scope ("%en0") has no place in a URL.
        let plain = ips.map { String($0.prefix { $0 != "%" }) }
        var seen = Set<String>()
        let usable = plain.filter { isUsable($0) && seen.insert($0).inserted }
        let ordered = usable.filter { !$0.contains(":") } + usable.filter { $0.contains(":") }
        let addresses = ordered.prefix(maxAddresses).compactMap { ip in
            Addresses.normalize("\(scheme)://\(ip.contains(":") ? "[\(ip)]" : ip):\(port)")
        }
        guard !addresses.isEmpty else { return nil }
        let id = PlainText.line(txt["id"], nameLength)
        let names = [txt["name"], instance].map { PlainText.line($0, nameLength) }
        return Announcement(
            serverId: id.isEmpty ? nil : id,
            name: names.first { !$0.isEmpty } ?? "LisekMovie",
            addresses: addresses
        )
    }

    /// A numeric address on the local network; link-local IPv6 needs the interface as well.
    private static func isUsable(_ ip: String) -> Bool {
        let h = ip.lowercased()
        if h.contains(":") { return !h.hasPrefix("fe8") && !h.hasPrefix("fe9") && !h.hasPrefix("fea") && !h.hasPrefix("feb") && Addresses.isLocalHost(h) }
        return h.contains(".") && h.allSatisfy { $0.isNumber || $0 == "." } && Addresses.isLocalHost(h)
    }

    /// Asks the announced addresses with `hello` (`/api/client/hello`). Nil when none of them
    /// is the announced LisekMovie server.
    func check(_ hello: (URL) async throws -> ClientHello) async -> FoundServer? {
        for address in addresses {
            guard let answer = try? await hello(address), answer.product == "lisek-server" else { continue }
            if let serverId, let own = answer.serverId, serverId != own { continue }
            let ownName = PlainText.line(answer.serverName, Self.nameLength)
            return FoundServer(
                id: serverId ?? answer.serverId ?? Addresses.key(address),
                name: ownName.isEmpty ? name : ownName,
                address: address
            )
        }
        return nil
    }
}

/// A server on the local network that answered as announced.
struct FoundServer: Identifiable, Equatable {
    /// The server id, or the address when the server sent no id.
    var id: String
    var name: String
    var address: URL
}

extension Array where Element == FoundServer {
    /// The list with `found` added; a server announced again replaces its older entry.
    func with(_ found: FoundServer) -> [FoundServer] {
        (filter { $0.id != found.id } + [found]).sorted {
            ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id)
        }
    }
}
