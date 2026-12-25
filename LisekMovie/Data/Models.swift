import Foundation

// Data types the server sends and receives (the subset this client uses).
// JSON keys are snake_case; ApiClient converts them to camelCase. Every field a
// server could leave out is optional, so an older or newer server does not break
// decoding. Image fields (`*Url`) are server-relative paths: ApiClient.absolute().

struct Health: Decodable {
    var status: String?
    var service: String?
    var version: String?
}

struct ServerStatus: Decodable {
    var setupRequired: Bool?
    var databaseConnected: Bool?
}

struct User: Decodable {
    var id: String?
    var username: String?
    var isAdmin: Bool?
    var mustChangePassword: Bool?
    var uiLanguage: String?
}

struct LoginRequest: Encodable {
    var username: String
    var password: String
    var client: String
    var device: String
    var deviceId: String
    var clientVersion: String
    /// Asks for a refresh token; older servers ignore it.
    var refresh = true
}

/// `POST /api/auth/refresh`.
struct RefreshRequest: Encodable {
    var refreshToken: String
}

struct LoginResponse: Decodable {
    var token: String
    /// Nil on servers without refresh tokens.
    var refreshToken: String?
    /// Seconds `token` lives, when it can be renewed.
    var expiresIn: Int?
    var user: User?
}

/// `POST /api/auth/password`; `currentPassword` is left out in a session that
/// must first change its temporary password.
struct PasswordRequest: Encodable {
    var currentPassword: String?
    var newPassword: String
}

/// `POST /api/auth/device/start`.
struct DeviceCodeStartRequest: Encodable {
    var client: String
    var device: String
    var deviceId: String
    var clientVersion: String
    var platform = "ios"
}

/// The code to approve on another device.
struct DeviceCodeStart: Decodable, Equatable {
    /// Secret the app polls with; never shown.
    var deviceCode: String
    /// What the user types, e.g. `ACDE-FGHJ`.
    var userCode: String
    /// Seconds between polls.
    var interval: Int?
}

/// `POST /api/auth/device/token`.
struct DeviceCodeTokenRequest: Encodable {
    var deviceCode: String
    /// Asks for a session that the app renews by itself.
    var refresh = true
}

/// One poll of a device code.
enum DevicePoll {
    /// Not decided yet: poll again after the interval.
    case pending
    /// Polled too fast: wait 5 s longer from now on.
    case slowDown
    case denied
    case expired
    case approved(LoginResponse)
}

struct LanguageRequest: Encodable {
    var uiLanguage: String
}

struct MediaItem: Decodable, Identifiable, Hashable {
    var id: String
    var title: String?
    var itemType: String?
    var year: Int?
    var overview: String?
    var posterUrl: String?
    var backdropUrl: String?
    var logoUrl: String?
    var season: Int?
    var episode: Int?
    var badge: String?
    var certification: String?

    var isSeries: Bool { itemType == "series" || itemType == "tv_show" || itemType == "show" }
    var isEpisode: Bool { itemType == "episode" }
    var displayTitle: String { title ?? "" }
}

struct HomeFeed: Decodable {
    var hero: MediaItem?
    var top10: [MediaItem]?
    var recentlyAdded: [MediaItem]?
    var recommended: [MediaItem]?
    var popular: [MediaItem]?
}

/// One entry of `GET /api/me/list`: the viewer's state of one item.
struct WatchState: Decodable, Identifiable, Hashable {
    var id: String
    var title: String?
    var itemType: String?
    var season: Int?
    var episode: Int?
    var positionSeconds: Double?
    var durationSeconds: Double?
    var watched: Bool?
    var favorite: Bool?

    /// Started and not finished: what "continue watching" lists (same rule as the web panel).
    var inProgress: Bool {
        watched != true && (positionSeconds ?? 0) > 0 && (durationSeconds ?? 0) > 0
    }

    var progress: Double {
        guard let d = durationSeconds, d > 0 else { return 0 }
        return min(max((positionSeconds ?? 0) / d, 0), 1)
    }

    var minutesLeft: Int {
        max(1, Int((((durationSeconds ?? 0) - (positionSeconds ?? 0)) / 60).rounded()))
    }
}

struct Library: Decodable, Identifiable, Hashable {
    var id: String
    var name: String?
    var libraryType: String?
    var subtitle: String?
    var subtitleInNav: Bool?

    /// The administrator's subtitle ("Anime" of "Series"); nil when there is none.
    var subtitleText: String? {
        let text = (subtitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// The subtitle for the list of libraries, where the administrator can turn it off.
    var navSubtitle: String? { subtitleInNav == false ? nil : subtitleText }

    enum Kind { case video, music, audiobooks, ebooks }

    /// Nil: a kind this version does not know.
    var kind: Kind? {
        switch libraryType {
        case "movies"?, "tv_shows"?: return .video
        case "music"?: return .music
        case "audiobooks"?: return .audiobooks
        case "ebooks"?: return .ebooks
        default: return nil
        }
    }
}

struct LibraryPage: Decodable {
    var items: [MediaItem]?
    var page: Int?
    var pageSize: Int?
    var total: Int?

    var hasMore: Bool {
        max(page ?? 1, 1) * max(pageSize ?? 1, 1) < (total ?? 0)
    }
}

enum LibrarySort: String, CaseIterable, Identifiable {
    case titleAsc = "title_asc"
    case titleDesc = "title_desc"
    case recent = "recent"

    var id: String { rawValue }

    var labelKey: String {
        switch self {
        case .titleAsc: return "sort_title_asc"
        case .titleDesc: return "sort_title_desc"
        case .recent: return "sort_recent"
        }
    }
}

struct CrewMember: Decodable, Hashable {
    var name: String?
    var personId: String?
}

struct VideoSummary: Decodable, Hashable {
    var label: String?
}

struct ItemDetails: Decodable {
    var originalTitle: String?
    var tagline: String?
    var genres: [String]?
    var runtimeMinutes: Int?
    var rating: Double?
    var directors: [CrewMember]?
    var writers: [CrewMember]?
    var studios: [String]?
    var video: VideoSummary?
}

struct ItemFlags: Decodable {
    var watched: Bool?
    var favorite: Bool?
}

/// `PUT /api/media/{id}/state`: only the fields sent change.
struct FlagsRequest: Encodable {
    var watched: Bool?
    var favorite: Bool?
}

struct SeasonCard: Decodable, Identifiable, Hashable {
    var season: Int
    var name: String?
    var airYear: Int?
    var episodeCount: Int?
    var unwatchedCount: Int?
    var posterUrl: String?
    var playId: String?

    var id: Int { season }
}

struct SeasonCardsResponse: Decodable {
    var items: [SeasonCard]?
}

struct Episode: Decodable, Identifiable, Hashable {
    var id: String
    var episode: Int?
    var endEpisode: Int?
    var title: String?
    var overview: String?
    var runtimeMinutes: Int?
    var durationSeconds: Double?
    var positionSeconds: Double?
    var watched: Bool?
    var thumbUrl: String?

    var number: String {
        let e = episode ?? 0
        if let end = endEpisode, end > e { return "E\(e)-E\(end)" }
        return "E\(e)"
    }

    /// Watched share, or nil when not started or already watched.
    var progress: Double? {
        guard watched != true, let p = positionSeconds, p > 0 else { return nil }
        let d = durationSeconds ?? runtimeMinutes.map { Double($0) * 60 } ?? 0
        guard d > 0 else { return nil }
        return min(max(p / d, 0), 1)
    }
}

struct SeasonPage: Decodable {
    var season: Int?
    var name: String?
    var episodes: [Episode]?
}

// MARK: - Playback (`POST /api/media/{id}/playback`)

/// What this device can decode. The server uses `deny_unknown_fields`: send only these.
struct ClientCapabilities: Encodable {
    var family: String
    var containers: [String]
    var videoCodecs: [String]
    var audioCodecs: [String]
    var maxAudioChannels: Int
    var hdrFormats: [String]
    var hls: String
    var interlaced: Bool
    var maxWidth: Int
    var maxHeight: Int
}

/// Body of a playback start. Nil fields are left out (`deny_unknown_fields` on the server).
struct StartRequest: Encodable {
    var client: ClientCapabilities?
    var startPositionSeconds: Double?
    var audioStreamIndex: Int?
    /// Only for subtitles the server has to put into the picture or the stream.
    var subtitle: String?
    var maxHeight: Int?
    var maxBitrateKbps: Int?
}

struct StartResponse: Decodable {
    var sessionId: String
    var itemId: String
    var title: String?
    var streamUrl: String
    var positionSeconds: Double?
    var durationSeconds: Double?
    var mode: String?
    var hls: Bool?
    var reasons: [String]?
    var sourceHeight: Int?
    var delivered: DeliveredStreams?
    var audioTracks: [AudioTrack]?
    var selectedAudioStreamIndex: Int?
    var subtitleTracks: [SubtitleTrack]?
    var selectedSubtitle: String?
    /// `external`, `hls` or `burn_in`.
    var subtitleDelivery: String?
}

/// What the server actually sends (statistics).
struct DeliveredStreams: Decodable {
    var videoCodec: String?
    var width: Int?
    var height: Int?
    var toneMapped: Bool?
    var audioCodec: String?
    var audioChannels: Int?
}

struct PlaybackProgress: Encodable {
    var sessionId: String
    var positionSeconds: Double
    var durationSeconds: Double
    var paused: Bool
    /// heartbeat, play, pause, seek, ended or stop.
    var event: String
}

struct ProgressAck: Decodable {
    var resumePositionSeconds: Double?
    var watched: Bool?
    var nextReportSeconds: Int?
}

struct NextEpisode: Decodable {
    var id: String?
    var title: String?
}

// MARK: - Downloads

/// `GET /api/me/access`: what this account may do.
struct MyAccess: Decodable {
    var canDownload: Bool?
}

/// `POST /api/media/{id}/download-ticket`: an address for the original file that needs no
/// sign-in header, for some hours.
struct DownloadTicket: Decodable {
    var url: String
    var fileName: String?
    var sizeBytes: Int64?
}

// MARK: - Search

struct EpisodeHit: Decodable, Identifiable, Hashable {
    var id: String
    var seriesTitle: String?
    var season: Int?
    var episode: Int?
    var title: String?
    var thumbUrl: String?
}

struct SearchResults: Decodable {
    var movies: [MediaItem]?
    var series: [MediaItem]?
    var episodes: [EpisodeHit]?

    var isEmpty: Bool {
        (movies ?? []).isEmpty && (series ?? []).isEmpty && (episodes ?? []).isEmpty
    }
}

struct ErrorBody: Decodable {
    var errorCode: String?
    var message: String?
    /// Seconds to wait before the next try (with 429).
    var retryAfter: Double?
}
