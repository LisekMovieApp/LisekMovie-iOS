import Foundation

/// The part of `GET /api/client/hello` this client reads: who the server is and what it can do.
struct ClientHello: Decodable {
    var product: String?
    var serverId: String?
    var serverName: String?
    var features: [String]?
    /// Widths the server scales posters and backdrops to (`?w=`).
    var imageVariants: [Int]?

    func has(_ feature: String) -> Bool { product == "lisek-server" && features?.contains(feature) == true }

    /// The address of a picture just large enough for `width` × `height` pixels; nil when it
    /// has to be loaded as it is. Only plain artwork of the active server, never signed
    /// addresses or other servers.
    func variant(of url: URL, base: URL, width: Int, height: Int) -> URL? {
        guard has("image_variants"), let steps = imageVariants, width > 0, height > 0 else { return nil }
        let address = url.absoluteString
        let prefix = Addresses.key(base) + "/api/media/"
        guard address.hasPrefix(prefix), !address.contains("?"), !address.contains("#") else { return nil }
        let path = address.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: false)
        guard path.count == 2, !path[0].isEmpty else { return nil }
        let needed: Int
        switch path[1] {
        case "poster": needed = max(width, (height * 2 + 2) / 3)
        case "backdrop", "thumb": needed = max(width, (height * 16 + 8) / 9)
        default: return nil
        }
        guard let step = steps.filter({ $0 >= needed }).min() else { return nil }
        return URL(string: address + "?w=\(step)")
    }
}

/// What the active server said about itself, asked once for all screens. A failed question
/// is asked again after a while.
actor HelloCache {
    private var asked: (base: URL, at: Date, answer: Task<ClientHello?, Never>)?

    func hello(_ base: URL, ask: @escaping @Sendable () async -> ClientHello?) async -> ClientHello? {
        if let asked, asked.base == base, Date().timeIntervalSince(asked.at) < 15 * 60 {
            let known = await asked.answer.value
            if known != nil || Date().timeIntervalSince(asked.at) < 30 { return known }
        }
        // Somebody else may have asked again while this call waited.
        if let asked, asked.base == base, Date().timeIntervalSince(asked.at) < 30 { return await asked.answer.value }
        let answer = Task { await ask() }
        asked = (base, Date(), answer)
        return await answer.value
    }
}
