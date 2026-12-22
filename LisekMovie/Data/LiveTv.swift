import Foundation

// Live television: the server's own channels (`/api/tv/*`), then the IPTV ones (`/api/livetv/*`).

struct LiveProgram: Decodable, Hashable {
    var title: String?
    var startsAt: String?
    var endsAt: String?

    var start: Date? { Self.date(startsAt) }

    /// How far it is, 0…1; nil when its times are unknown.
    func progress(at now: Date) -> Double? {
        guard let start, let end = Self.date(endsAt), end > start else { return nil }
        return min(max(now.timeIntervalSince(start) / end.timeIntervalSince(start), 0), 1)
    }

    /// `2026-12-09T18:00:00Z`, with fractions of a second and offsets too.
    static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        let plain = text.replacingOccurrences(of: "\\.\\d+", with: "", options: .regularExpression)
        return ISO8601DateFormatter().date(from: plain)
    }
}

struct LiveChannel: Decodable, Hashable, Identifiable {
    /// The server's id: an own channel and an IPTV one may share it.
    var channelId: String
    var name: String?
    var number: String?
    var groupTitle: String?
    var hasLogo: Bool?
    var logoUrl: String?
    var now: LiveProgram?
    var next: LiveProgram?
    /// One of the server's own channels, not IPTV.
    var own = false

    enum CodingKeys: String, CodingKey {
        case channelId = "id", name, number, groupTitle, hasLogo, logoUrl, now, next
    }

    var id: String { (own ? "own-" : "iptv-") + channelId }
    var title: String { [number, name].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ") }
}

struct LiveTvStatus: Decodable {
    var available: Bool?
    var channelCount: Int?
}

/// A channel somebody watches: `streamUrl` is an HLS playlist with a ticket in its path.
struct LiveSession: Decodable {
    var sessionId: String
    var streamUrl: String?
}

private struct LivePlayRequest: Encodable {
    var transcode: Bool
}

extension ApiClient {
    /// Whether this account has any channel.
    func liveTvAvailable() async -> Bool {
        async let own: [LiveChannel]? = try? get("api/tv/channels")
        async let iptv: LiveTvStatus? = try? get("api/livetv/status")
        let status = await iptv
        return await own?.isEmpty == false || (status?.available == true && (status?.channelCount ?? 0) > 0)
    }

    /// All channels; when one source fails, those of the other.
    func liveChannels() async throws -> [LiveChannel] {
        async let own = ownChannels()
        async let iptv = iptvChannels()
        let (a, b) = await (own, iptv)
        if case .failure = a, case .failure(let error) = b { throw error }
        return ((try? a.get()) ?? []) + ((try? b.get()) ?? [])
    }

    private func ownChannels() async -> Result<[LiveChannel], Error> {
        do {
            let channels: [LiveChannel] = try await get("api/tv/channels")
            return .success(channels.map { channel in
                var c = channel
                c.own = true
                c.logoUrl = channel.hasLogo == true ? "/api/tv/channels/\(seg(channel.channelId))/logo" : nil
                return c
            })
        } catch { return .failure(error) }
    }

    private func iptvChannels() async -> Result<[LiveChannel], Error> {
        do { return .success(try await get("api/livetv/channels")) } catch { return .failure(error) }
    }

    /// Starts a channel; the server may need half a minute. `transcode`: IPTV only, for
    /// streams the phone cannot play.
    func playLive(_ channel: LiveChannel, transcode: Bool) async throws -> LiveSession {
        let path = "api/\(channel.own ? "tv" : "livetv")/channels/\(seg(channel.channelId))/play"
        let body = channel.own ? Data("{}".utf8) : try encode(LivePlayRequest(transcode: transcode))
        return try decode(try await send("POST", path, body: body, timeout: 45))
    }

    /// The channel stops when nobody else watches it.
    func stopLive(_ session: LiveSession, own: Bool) async {
        _ = try? await send("DELETE", "api/\(own ? "tv" : "livetv")/sessions/\(seg(session.sessionId))")
    }
}

extension LiveChannel {
    /// Why a channel does not play, as a string key.
    static func problem(_ error: Error?) -> String {
        guard let error = error as? ApiError else { return "live_failed" }
        switch error.code {
        case "live_capacity_reached"?, "tv_capacity_reached"?: return "live_capacity"
        case "live_stream_unavailable"?, "tv_stream_unavailable"?: return "live_unavailable"
        case "channel_not_found"?: return "live_not_found"
        default: return error.status == 403 ? "live_forbidden" : error.status == 404 ? "live_not_found" : "live_failed"
        }
    }
}
