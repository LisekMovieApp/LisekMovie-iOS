import SwiftUI

/// Loads one thing and shows it, a spinner, or an error with "try again".
struct LoadedPage<Value, Content: View>: View {
    let load: () async throws -> Value
    @ViewBuilder let content: (Value) -> Content
    @State private var value: Value?
    @State private var failed = false

    var body: some View {
        Group {
            if let value {
                content(value)
            } else if failed {
                StateView(kind: .failed) { Task { await reload() } }
            } else {
                StateView(kind: .loading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .screen()
        .navigationBarTitleDisplayMode(.inline)
        .task { if value == nil { await reload() } }
        .refreshable { await reload() }
    }

    private func reload() async {
        failed = false
        do { value = try await load() } catch { failed = value == nil && !Task.isCancelled }
    }
}

/// Cover, title and facts at the top of a page.
struct CoverHeader: View {
    let path: String?
    var icon = "music.note"
    let title: String
    let lines: [String]

    var body: some View {
        VStack(spacing: 10) {
            Cover(path: path, icon: icon).frame(maxWidth: 240)
            Text(title).font(.title2.bold()).multilineTextAlignment(.center).foregroundColor(Theme.textPrimary)
            ForEach(lines.filter { !$0.isEmpty }, id: \.self) { Text($0).font(.subheadline).foregroundColor(Theme.textMuted) }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
    }
}

struct AlbumView: View {
    @EnvironmentObject private var app: AppModel
    let id: String

    var body: some View {
        LoadedPage(load: { try await app.api.album(id) }) { detail in
            let tracks = detail.tracks ?? []
            let length = tracks.reduce(0) { $0 + ($1.durationSeconds ?? 0) }
            ScrollView {
                VStack(spacing: 16) {
                    CoverHeader(path: detail.album.coverPath, title: detail.album.title ?? "", lines: [
                        [detail.album.year.map(String.init), detail.album.genre].compactMap { $0 }.joined(separator: " · "),
                        L.f("music_track_count", tracks.count) + (length > 0 ? " · " + clock(length) : ""),
                    ])
                    if let artist = detail.album.artist, !artist.isEmpty, let artistId = detail.album.artistId, !artistId.isEmpty {
                        NavigationLink(artist, value: Route.artist(artistId)).foregroundColor(Theme.gold)
                    } else if let artist = detail.album.artist, !artist.isEmpty {
                        Text(artist).foregroundColor(Theme.textMuted)
                    }
                    TrackList(tracks: tracks, numbered: true)
                }
                .padding(.vertical, 16)
            }
        }
    }
}

struct ArtistView: View {
    @EnvironmentObject private var app: AppModel
    let id: String

    var body: some View {
        LoadedPage(load: { try await app.api.artist(id) }) { detail in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(detail.name ?? "").font(.largeTitle.bold()).foregroundColor(Theme.textPrimary).padding(.horizontal, 16)
                    albums("music_albums", detail.albums)
                    if let top = detail.topTracks, !top.isEmpty {
                        title("music_top_tracks")
                        TrackList(tracks: top, numbered: false)
                    }
                    albums("music_appears_on", detail.appearsOn)
                }
                .padding(.vertical, 16)
            }
        }
    }

    private func title(_ key: String) -> some View {
        Text(L.t(key)).font(.title3.bold()).foregroundColor(Theme.textPrimary).padding(.horizontal, 16).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func albums(_ key: String, _ list: [Album]?) -> some View {
        if let list, !list.isEmpty {
            title(key)
            CoverGrid { ForEach(list) { AlbumCard(album: $0) } }
        }
    }
}

struct PlaylistView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var deleting = false

    var body: some View {
        LoadedPage(load: { try await app.api.playlist(id) }) { detail in
            let tracks = detail.tracks ?? []
            ScrollView {
                VStack(spacing: 16) {
                    CoverHeader(path: tracks.first { $0.coverPath != nil }?.coverPath, icon: "music.note.list", title: detail.name ?? "",
                                lines: [L.f("music_track_count", tracks.count)])
                    TrackList(tracks: tracks, numbered: false)
                }
                .padding(.vertical, 16)
            }
            .toolbar {
                Button { deleting = true } label: { Image(systemName: "trash") }.accessibilityLabel(L.t("music_delete_playlist"))
            }
            .confirmationDialog(L.f("music_delete_playlist_title", detail.name ?? ""), isPresented: $deleting, titleVisibility: .visible) {
                Button(L.t("music_delete_playlist"), role: .destructive, action: delete)
                Button(L.t("cancel"), role: .cancel) {}
            }
        }
    }

    private func delete() {
        Task {
            do {
                try await app.api.deletePlaylist(id)
                NotificationCenter.default.post(name: .lisekPlaylistsChanged, object: nil)
                dismiss()
            } catch {
                app.alert = L.t("music_action_failed")
            }
        }
    }
}
