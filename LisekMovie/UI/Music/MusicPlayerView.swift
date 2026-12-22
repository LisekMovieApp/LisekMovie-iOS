import SwiftUI

/// The music player: cover, controls, queue and lyrics.
struct MusicPlayerView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var music: MusicPlayer

    private enum Panel { case cover, queue, lyrics }
    @State private var panel = Panel.cover
    @State private var choosing = false

    var body: some View {
        if let track = music.current {
            NavigationStack {
                VStack(spacing: 18) {
                    switch panel {
                    case .cover: PlayerCover(picture: music.cover, icon: "music.note").frame(maxWidth: 360, maxHeight: .infinity)
                    case .queue: queue
                    case .lyrics: LyricsView(music: music, track: track).id(track.id)
                    }
                    VStack(spacing: 4) {
                        Text(track.title ?? "").font(.title3.bold()).foregroundColor(Theme.textPrimary).lineLimit(2).multilineTextAlignment(.center)
                        Text([track.artist, track.album].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.subheadline).foregroundColor(Theme.textMuted).lineLimit(1)
                        if music.failed { Text(L.t("music_player_failed")).font(.footnote).foregroundColor(Theme.error) }
                    }
                    AudioSeekBar(position: music.inside, length: music.lengthSeconds) { music.seek(to: $0) }
                    controls
                    HStack(spacing: 24) {
                        RoundButton(icon: "quote.bubble", label: L.t("music_lyrics"), size: 20, on: panel == .lyrics) { toggle(.lyrics) }
                        RoundButton(icon: "list.bullet", label: L.t("music_queue"), size: 20, on: panel == .queue) { toggle(.queue) }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .screen()
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: { Image(systemName: "chevron.down") }.accessibilityLabel(L.t("close"))
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            LikeButton(music: music, track: track)
                            Button { choosing = true } label: { Label(L.t("music_add_to_playlist"), systemImage: "music.note.list") }
                            Button(role: .destructive) { music.stop() } label: { Label(L.t("music_close"), systemImage: "xmark") }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel(L.t("music_more"))
                    }
                }
            }
            .sheet(isPresented: $choosing) { PlaylistPicker(track: track).environmentObject(app) }
        }
    }

    private func toggle(_ wanted: Panel) { panel = panel == wanted ? .cover : wanted }

    private var controls: some View {
        HStack(spacing: 10) {
            RoundButton(icon: "shuffle", label: L.t("music_shuffle"), size: 18, on: music.queue.shuffled) { music.toggleShuffle() }
            RoundButton(icon: "backward.fill", label: L.t("music_previous")) { music.previousTrack() }
            ZStack {
                RoundButton(icon: music.playing ? "pause.circle.fill" : "play.circle.fill", label: L.t(music.playing ? "player_pause" : "player_play"), size: 60, on: true) {
                    music.playing ? music.pause() : music.resume()
                }
                .opacity(music.buffering ? 0.3 : 1)
                if music.buffering { ProgressView() }
            }
            RoundButton(icon: "forward.fill", label: L.t("music_next")) { music.nextTrack() }
            RoundButton(icon: music.queue.repeating == .one ? "repeat.1" : "repeat", label: L.t(repeatLabel), size: 18, on: music.queue.repeating != .off) {
                music.cycleRepeat()
            }
        }
    }

    private var repeatLabel: String {
        switch music.queue.repeating {
        case .off: return "music_repeat_off"
        case .all: return "music_repeat_all"
        case .one: return "music_repeat_one"
        }
    }

    private var queue: some View {
        ScrollViewReader { scroll in
            List {
                ForEach(Array(music.queue.entries.enumerated()), id: \.element.id) { n, entry in
                    Button { music.jump(to: n) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.track.title ?? "").foregroundColor(n == music.queue.index ? Theme.gold : Theme.textPrimary).lineLimit(1)
                            Text(entry.track.artist ?? "").font(.caption).foregroundColor(Theme.textMuted).lineLimit(1)
                        }
                    }
                    .listRowBackground(Color.clear)
                    .swipeActions {
                        Button(L.t("delete"), role: .destructive) { music.remove(at: n) }.accessibilityLabel(L.t("music_remove_from_queue"))
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .onAppear { if music.queue.entries.indices.contains(music.queue.index) { scroll.scrollTo(music.queue.entries[music.queue.index].id, anchor: .center) } }
        }
    }
}

/// The words of a track; timed ones follow the music, and a tap goes to their place.
private struct LyricsView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var music: MusicPlayer
    let track: Track
    @State private var lines: [Lyrics.Line]?

    private var now: Int? { lines?.lastIndex { ($0.at ?? .infinity) <= music.inside + 0.2 } }

    var body: some View {
        Group {
            if let lines, !lines.isEmpty {
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(spacing: 14) {
                            ForEach(lines.indices, id: \.self) { n in
                                let line = lines[n]
                                Text(line.text.isEmpty ? " " : line.text)
                                    .font(.title3.weight(n == now ? .bold : .regular))
                                    .foregroundColor(line.at == nil || n == now ? Theme.textPrimary : Theme.textSubtle)
                                    .multilineTextAlignment(.center)
                                    .id(n)
                                    .onTapGesture { if let at = line.at { music.seek(to: at) } }
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 60)
                    }
                    .onChange(of: now) { n in
                        if let n { withAnimation { scroll.scrollTo(n, anchor: .center) } }
                    }
                }
            } else if lines != nil {
                Text(L.t("music_no_lyrics")).foregroundColor(Theme.textMuted)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            guard track.hasLyrics == true else { return lines = [] }
            lines = (try? await app.api.lyrics(track.id))??.lines ?? []
        }
    }
}
