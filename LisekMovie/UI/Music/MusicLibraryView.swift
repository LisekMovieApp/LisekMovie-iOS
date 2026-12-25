import SwiftUI

/// One music library: albums, artists, tracks, genres, playlists and liked tracks.
struct MusicLibraryView: View {
    @EnvironmentObject private var app: AppModel
    let library: Library

    private struct Request: Hashable {
        var tab = MusicTab.albums
        var genre: String?
        var query = ""
    }

    @State private var request = Request()
    @State private var albums: [Album] = []
    @State private var artists: [Artist] = []
    @State private var tracks: [Track] = []
    @State private var genres: [MusicGenre] = []
    @State private var playlists: [Playlist] = []
    @State private var loading = true
    @State private var failed = false
    @State private var hasMore = false

    private let page = 100

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                LibrarySubtitle(library: library)
                tabs
                if let genre = request.genre, request.tab == .albums || request.tab == .tracks {
                    Button { request.genre = nil } label: { Label(L.f("music_genre_clear", genre), systemImage: "xmark") }
                        .buttonStyle(SoftButtonStyle())
                        .padding(.horizontal, 16)
                }
                if failed {
                    StateView(kind: .failed) { Task { await load(request) } }
                } else if loading, isEmpty {
                    StateView(kind: .loading)
                } else if isEmpty {
                    Text(L.t(request.query.isEmpty ? (request.tab == .genres ? "music_no_genres" : "music_empty") : "nothing_found"))
                        .foregroundColor(Theme.textMuted).frame(maxWidth: .infinity).padding(32)
                } else {
                    content
                }
            }
            .padding(.vertical, 12)
        }
        .screen()
        .navigationTitle(library.name ?? "")
        .searchable(text: $request.query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: L.t("filter_title"))
        .task(id: request) {
            // Typing: wait a moment so every key does not start a request.
            if !request.query.isEmpty { try? await Task.sleep(nanoseconds: 350_000_000) }
            if !Task.isCancelled { await load(request) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .lisekPlaylistsChanged)) { _ in
            if request.tab == .playlists { Task { await load(request) } }
        }
    }

    private var isEmpty: Bool {
        switch request.tab {
        case .albums: return albums.isEmpty
        case .artists: return artists.isEmpty
        case .tracks, .liked: return tracks.isEmpty
        case .genres: return genres.isEmpty
        case .playlists: return playlists.isEmpty
        }
    }

    private var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(MusicTab.allCases) { tab in
                    Chip(title: L.t("music_" + tab.rawValue), selected: tab == request.tab) { request.tab = tab }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch request.tab {
        case .albums:
            CoverGrid { ForEach(albums) { AlbumCard(album: $0) } }
        case .artists:
            CoverGrid { ForEach(artists) { ArtistCard(artist: $0) } }
        case .genres:
            CoverGrid {
                ForEach(genres) { genre in
                    Button { request = Request(tab: .albums, genre: genre.name) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(genre.name).font(.subheadline.weight(.semibold)).foregroundColor(Theme.textPrimary).lineLimit(1)
                            Text(L.f("music_album_count", genre.albumCount ?? 0)).font(.caption).foregroundColor(Theme.textMuted)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
                    }
                    .buttonStyle(.plain)
                }
            }
        case .playlists:
            CoverGrid {
                ForEach(playlists) { playlist in
                    NavigationLink(value: Route.playlist(playlist.id)) {
                        CoverLabel(path: nil, icon: "music.note.list", title: playlist.name, line: L.f("music_track_count", playlist.trackCount ?? 0))
                    }
                    .buttonStyle(.plain)
                }
            }
        case .tracks, .liked:
            TrackList(tracks: tracks, numbered: false) {
                if hasMore { Task { await loadMore() } }
            }
        }
    }

    private func load(_ r: Request) async {
        loading = true
        failed = false
        do {
            let q = r.query.trimmingCharacters(in: .whitespaces)
            func has(_ texts: String?...) -> Bool { q.isEmpty || texts.contains { $0?.localizedCaseInsensitiveContains(q) == true } }
            switch r.tab {
            case .albums:
                let new = try await app.api.musicAlbums(library.id, query: q, genre: r.genre)
                if r == request { albums = new }
            case .artists:
                let new = try await app.api.musicArtists(library.id, query: q)
                if r == request { artists = new }
            case .tracks:
                tracks = []
                let new = try await app.api.musicTracks(library.id, query: q, genre: r.genre, limit: page, offset: 0)
                if r == request { tracks = new; hasMore = new.count >= page }
            case .genres:
                let new = try await app.api.musicGenres(library.id).filter { has($0.name) }
                if r == request { genres = new }
            // Playlists and likes belong to the account: one list, filtered here.
            case .playlists:
                let new = try await app.api.playlists().filter { has($0.name) }
                if r == request { playlists = new }
            case .liked:
                tracks = []
                let new = try await app.api.likedTracks()
                    .filter { ($0.libraryId ?? library.id) == library.id && has($0.title, $0.artist, $0.album) }
                if r == request { tracks = new; hasMore = false }
            }
            if r == request { loading = false }
        } catch {
            guard r == request, !Task.isCancelled else { return }
            loading = false
            failed = true
        }
    }

    private func loadMore() async {
        let r = request
        guard !loading, r.tab == .tracks else { return }
        loading = true
        let more = try? await app.api.musicTracks(library.id, query: r.query, genre: r.genre, limit: page, offset: tracks.count)
        guard r == request else { return }
        loading = false
        tracks += more ?? []
        hasMore = (more?.count ?? 0) >= page
    }
}

extension Notification.Name {
    static let lisekPlaylistsChanged = Notification.Name("lisekPlaylistsChanged")
}

/// A choice in a row of choices.
struct Chip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundColor(selected ? .black : Theme.textPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(selected ? Theme.gold : Theme.white10)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct CoverGrid<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 220), spacing: 14, alignment: .top)], spacing: 18, content: content)
            .padding(.horizontal, 16)
    }
}

/// A square cover over an icon that shows while there is none.
struct Cover: View {
    let path: String?
    var icon = "music.note"

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                ZStack {
                    Theme.surface
                    Image(systemName: icon).font(.title).foregroundColor(Theme.textSubtle)
                    if path != nil { RemoteImage(path: path) }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
            .accessibilityHidden(true)
    }
}

struct CoverLabel: View {
    let path: String?
    var icon = "music.note"
    let title: String?
    var line: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Cover(path: path, icon: icon)
            Text(title ?? "").font(.subheadline.weight(.medium)).foregroundColor(Theme.textPrimary).lineLimit(1)
            if let line, !line.isEmpty { Text(line).font(.caption).foregroundColor(Theme.textMuted).lineLimit(1) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct AlbumCard: View {
    let album: Album

    var body: some View {
        NavigationLink(value: Route.album(album.id)) {
            CoverLabel(path: album.coverPath, title: album.title, line: [album.artist, album.year.map(String.init)].compactMap { $0 }.joined(separator: " · "))
        }
        .buttonStyle(.plain)
    }
}

struct ArtistCard: View {
    let artist: Artist

    var body: some View {
        NavigationLink(value: Route.artist(artist.id)) {
            CoverLabel(path: artist.coverPath, icon: "person.fill", title: artist.name, line: L.f("music_album_count", artist.albumCount ?? 0))
        }
        .buttonStyle(.plain)
    }
}
