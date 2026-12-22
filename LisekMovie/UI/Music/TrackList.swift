import SwiftUI

/// "Play" and "Shuffle", then one row per track.
struct TrackList: View {
    @EnvironmentObject private var app: AppModel
    let tracks: [Track]
    let numbered: Bool
    /// The last row came into view.
    var atEnd: () -> Void = {}

    var body: some View {
        if !tracks.isEmpty {
            HStack(spacing: 10) {
                Button { app.music.play(tracks) } label: { Label(L.t("play"), systemImage: "play.fill") }
                    .buttonStyle(GoldButtonStyle())
                Button { app.music.play(tracks, shuffled: true) } label: { Label(L.t("music_shuffle"), systemImage: "shuffle") }
                    .buttonStyle(SoftButtonStyle())
            }
            .padding(.horizontal, 16)
            LazyVStack(spacing: 0) {
                ForEach(Array(tracks.enumerated()), id: \.offset) { n, track in
                    TrackRow(music: app.music, track: track, number: numbered ? track.trackNumber ?? n + 1 : nil) {
                        app.music.play(tracks, at: n)
                    }
                    .onAppear { if n == tracks.count - 1 { atEnd() } }
                }
            }
        }
    }
}

/// One track; its menu queues, likes and adds it to a playlist.
struct TrackRow: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var music: MusicPlayer
    let track: Track
    let number: Int?
    let play: () -> Void
    @State private var choosing = false

    var body: some View {
        let current = music.current?.id == track.id
        HStack(spacing: 12) {
            Button(action: play) {
                HStack(spacing: 12) {
                    if let number {
                        Text("\(number)").font(.footnote.monospacedDigit()).foregroundColor(Theme.textMuted).frame(width: 28)
                    } else {
                        Cover(path: track.coverPath).frame(width: 44)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title ?? "").foregroundColor(current ? Theme.gold : Theme.textPrimary).lineLimit(1)
                        Text(track.artist ?? "").font(.caption).foregroundColor(Theme.textMuted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if music.isLiked(track) {
                        Image(systemName: "heart.fill").font(.caption).foregroundColor(Theme.gold).accessibilityLabel(L.t("music_liked"))
                    }
                    if let d = track.durationSeconds, d > 0 {
                        Text(clock(d)).font(.caption.monospacedDigit()).foregroundColor(Theme.textMuted)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            Menu { TrackMenu(music: music, track: track, choosing: $choosing) } label: {
                Image(systemName: "ellipsis").foregroundColor(Theme.textMuted).frame(width: 36, height: 36)
            }
            .accessibilityLabel(L.t("music_more"))
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
        .sheet(isPresented: $choosing) { PlaylistPicker(track: track).environmentObject(app) }
    }
}

struct TrackMenu: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var music: MusicPlayer
    let track: Track
    @Binding var choosing: Bool

    var body: some View {
        Button { music.playNext([track]) } label: { Label(L.t("music_play_next"), systemImage: "text.line.first.and.arrowtriangle.forward") }
        Button { music.enqueue([track]) } label: { Label(L.t("music_add_to_queue"), systemImage: "text.append") }
        LikeButton(music: music, track: track)
        Button { choosing = true } label: { Label(L.t("music_add_to_playlist"), systemImage: "music.note.list") }
    }
}

struct LikeButton: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var music: MusicPlayer
    let track: Track

    var body: some View {
        let liked = music.isLiked(track)
        Button {
            Task {
                do { try await music.like(track, !liked) } catch { app.alert = L.t("music_action_failed") }
            }
        } label: {
            Label(L.t(liked ? "music_unlike" : "music_like"), systemImage: liked ? "heart.fill" : "heart")
        }
    }
}

/// Adds a track to one of the account's playlists or to a new one.
struct PlaylistPicker: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    let track: Track
    @State private var playlists: [Playlist] = []
    @State private var name = ""
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField(L.t("music_new_playlist"), text: $name)
                    Button(L.t("music_create_playlist")) {
                        let name = self.name.trimmingCharacters(in: .whitespaces)
                        run { try await app.api.createPlaylist(name, [track.id]) }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    if failed { Text(L.t("music_action_failed")).foregroundColor(Theme.error) }
                }
                Section {
                    ForEach(playlists) { playlist in
                        Button { run { try await app.api.addToPlaylist(playlist.id, [track.id]) } } label: {
                            Label(playlist.name ?? "", systemImage: "music.note.list").foregroundColor(Theme.textPrimary)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .screen()
            .navigationTitle(L.t("music_add_to_playlist"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L.t("cancel")) { dismiss() } } }
            .task { playlists = (try? await app.api.playlists()) ?? [] }
        }
        .preferredColorScheme(.dark)
    }

    private func run(_ action: @escaping () async throws -> Void) {
        failed = false
        Task {
            do {
                try await action()
                NotificationCenter.default.post(name: .lisekPlaylistsChanged, object: nil)
                dismiss()
            } catch {
                failed = true
            }
        }
    }
}
