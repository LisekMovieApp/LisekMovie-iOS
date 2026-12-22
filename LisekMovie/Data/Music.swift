import Foundation

// The music library (`/api/music/*`; LisekMovie-Desktop crates/lisek-core/src/music.rs).

struct Album: Decodable, Identifiable, Hashable {
    var id: String
    var title: String?
    var artist: String?
    var artistId: String?
    var year: Int?
    var genre: String?
    var trackCount: Int?
    var hasCover: Bool?

    var coverPath: String? { hasCover == true ? "/api/music/albums/\(id)/cover" : nil }
}

struct Artist: Decodable, Identifiable, Hashable {
    var id: String
    var name: String?
    var albumCount: Int?
    /// An album of the artist that has a cover.
    var coverAlbumId: String?

    var coverPath: String? { coverAlbumId.map { "/api/music/albums/\($0)/cover" } }
}

struct Track: Decodable, Identifiable, Hashable {
    var id: String
    var libraryId: String?
    var title: String?
    var artist: String?
    var artistId: String?
    var album: String?
    var albumId: String?
    var trackNumber: Int?
    var durationSeconds: Double?
    var hasCover: Bool?
    var hasLyrics: Bool?
    var liked: Bool?
    /// False: the server converts the stream.
    var native: Bool?

    var coverPath: String? { hasCover == true ? albumId.map { "/api/music/albums/\($0)/cover" } : nil }
    var streamPath: String { "/api/music/tracks/\(id)/stream" }
}

struct AlbumDetail: Decodable {
    var album: Album
    var tracks: [Track]?
}

struct ArtistDetail: Decodable {
    var id: String
    var name: String?
    var albums: [Album]?
    /// Albums of other artists with tracks by this one.
    var appearsOn: [Album]?
    var topTracks: [Track]?
}

struct MusicGenre: Decodable, Identifiable, Hashable {
    var name: String
    var albumCount: Int?
    var id: String { name }
}

struct Playlist: Decodable, Identifiable, Hashable {
    var id: String
    var name: String?
    var trackCount: Int?
}

struct PlaylistDetail: Decodable {
    var id: String
    var name: String?
    var tracks: [Track]?
}

struct PlaylistRequest: Encodable {
    var name: String
    var trackIds: [String]
}

struct TrackIdsRequest: Encodable {
    var trackIds: [String]
}

struct LikeRequest: Encodable {
    var liked: Bool
}

/// `GET /api/music/tracks/{id}/lyrics`.
struct Lyrics: Decodable, Equatable {
    /// `lrc` (timed lines) or `plain`.
    var kind: String?
    var text: String?

    struct Line: Equatable {
        /// Nil in lyrics without times.
        var at: Double?
        var text: String
    }

    var timed: Bool { kind == "lrc" }

    /// The lines, those with times in their order.
    var lines: [Line] {
        let raw = (text ?? "").components(separatedBy: .newlines)
        guard timed else { return raw.map { Line(at: nil, text: $0) } }
        var out: [Line] = []
        for line in raw {
            var rest = Substring(line.trimmingCharacters(in: .whitespaces))
            var times: [Double] = []
            while rest.first == "[", let end = rest.firstIndex(of: "]") {
                if let time = Self.time(rest[rest.index(after: rest.startIndex)..<end]) { times.append(time) }
                rest = rest[rest.index(after: end)...]
            }
            let text = rest.trimmingCharacters(in: .whitespaces)
            out += times.map { Line(at: $0, text: text) }
        }
        return out.enumerated().sorted { ($0.element.at ?? 0, $0.offset) < ($1.element.at ?? 0, $1.offset) }.map(\.element)
    }

    /// `mm:ss.xx` in seconds; tags like `ar:Name` give nil.
    private static func time(_ stamp: Substring) -> Double? {
        let parts = stamp.split(separator: ":", maxSplits: 1)
        guard parts.count == 2,
              let minutes = Double(parts[0].trimmingCharacters(in: .whitespaces)),
              let seconds = Double(parts[1].trimmingCharacters(in: .whitespaces)) else { return nil }
        return minutes * 60 + seconds
    }
}

/// `POST /api/activity/heartbeat`: what the music player plays.
struct ListeningBeat: Encodable {
    var kind = "music"
    var subjectId: String
    var positionSeconds: Double
    var durationSeconds: Double?
    var playing: Bool
    var ended: Bool
}

enum MusicTab: String, CaseIterable, Identifiable {
    case albums, artists, tracks, genres, playlists, liked
    var id: String { rawValue }
}

extension ApiClient {
    func musicAlbums(_ library: String, query: String, genre: String?) async throws -> [Album] {
        try await get("api/music/\(seg(library))/albums?limit=2000" + filter(query, genre))
    }

    func musicArtists(_ library: String, query: String) async throws -> [Artist] {
        try await get("api/music/\(seg(library))/artists?limit=2000" + filter(query, nil))
    }

    func musicTracks(_ library: String, query: String, genre: String?, limit: Int, offset: Int) async throws -> [Track] {
        try await get("api/music/\(seg(library))/tracks?limit=\(limit)&offset=\(offset)" + filter(query, genre))
    }

    func musicGenres(_ library: String) async throws -> [MusicGenre] { try await get("api/music/\(seg(library))/genres") }

    /// The server searches from two characters on.
    private func filter(_ query: String, _ genre: String?) -> String {
        let q = query.trimmingCharacters(in: .whitespaces)
        return (q.count >= 2 ? "&q=\(seg(q))" : "") + (genre.map { "&genre=\(seg($0))" } ?? "")
    }

    func album(_ id: String) async throws -> AlbumDetail { try await get("api/music/albums/\(seg(id))") }
    func artist(_ id: String) async throws -> ArtistDetail { try await get("api/music/artists/\(seg(id))") }
    func likedTracks() async throws -> [Track] { try await get("api/music/liked") }

    func like(_ track: String, _ liked: Bool) async throws {
        _ = try await send("PUT", "api/music/tracks/\(seg(track))/like", body: encode(LikeRequest(liked: liked)))
    }

    /// Nil when the track has none.
    func lyrics(_ track: String) async throws -> Lyrics? {
        do {
            return try await get("api/music/tracks/\(seg(track))/lyrics")
        } catch let e as ApiError where e.status == 404 {
            return nil
        }
    }

    func playlists() async throws -> [Playlist] { try await get("api/music/playlists") }
    func playlist(_ id: String) async throws -> PlaylistDetail { try await get("api/music/playlists/\(seg(id))") }

    func createPlaylist(_ name: String, _ tracks: [String]) async throws {
        _ = try await send("POST", "api/music/playlists", body: encode(PlaylistRequest(name: name, trackIds: tracks)))
    }

    func addToPlaylist(_ id: String, _ tracks: [String]) async throws {
        _ = try await send("POST", "api/music/playlists/\(seg(id))/tracks", body: encode(TrackIdsRequest(trackIds: tracks)))
    }

    func deletePlaylist(_ id: String) async throws { _ = try await send("DELETE", "api/music/playlists/\(seg(id))") }

    func listening(_ beat: ListeningBeat) async throws { _ = try await send("POST", "api/activity/heartbeat", body: encode(beat)) }
}
