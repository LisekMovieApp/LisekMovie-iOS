import SwiftUI

/// What plays in the background, above the tabs; a tap opens its player.
struct AudioBar: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var music: MusicPlayer
    @ObservedObject var book: BookPlayer
    @State private var open = false

    var body: some View {
        Group {
            if let detail = book.detail {
                bar(book, picture: book.cover, icon: "book.fill", title: detail.book.title, line: detail.book.author, failed: book.failed, playing: book.playing)
            } else if let track = music.current {
                bar(music, picture: music.cover, icon: "music.note", title: track.title, line: track.artist, failed: music.failed, playing: music.playing)
            }
        }
        .sheet(isPresented: $open) {
            Group {
                if book.active { BookPlayerView(book: book) } else { MusicPlayerView(music: music) }
            }
            .environmentObject(app)
            .preferredColorScheme(.dark)
            .tint(Theme.gold)
        }
        // The player's window closes with what it plays.
        .onChange(of: book.active || music.active) { if !$0 { open = false } }
    }

    private func bar(_ playback: Playback, picture: UIImage?, icon: String, title: String?, line: String?, failed: Bool, playing: Bool) -> some View {
        HStack(spacing: 12) {
            Button { open = true } label: {
                HStack(spacing: 12) {
                    PlayerCover(picture: picture, icon: icon).frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title ?? "").font(.subheadline.weight(.semibold)).foregroundColor(Theme.textPrimary).lineLimit(1)
                        Text(failed ? L.t("music_player_failed") : line ?? "")
                            .font(.caption).foregroundColor(failed ? Theme.error : Theme.textMuted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint(L.t("audio_open"))
            Button { playing ? playback.pause() : playback.resume() } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill").font(.title3).frame(width: 44, height: 44)
            }
            .accessibilityLabel(L.t(playing ? "player_pause" : "player_play"))
            Button { playback.stop() } label: {
                Image(systemName: "xmark").foregroundColor(Theme.textMuted).frame(width: 36, height: 44)
            }
            .accessibilityLabel(L.t("music_close"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Theme.surface)
        .overlay(alignment: .top) { Theme.border.frame(height: 0.5) }
    }
}

struct PlayerCover: View {
    let picture: UIImage?
    let icon: String

    var body: some View {
        ZStack {
            Theme.surfaceRaised
            if let picture {
                Image(uiImage: picture).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: icon).font(.title2).foregroundColor(Theme.textSubtle)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
        .accessibilityHidden(true)
    }
}

/// Place in a track or book, with the times under it.
struct AudioSeekBar: View {
    let position: Double
    let length: Double
    let seek: (Double) -> Void
    @State private var dragged: Double?

    var body: some View {
        let now = dragged ?? min(position, max(length, 0))
        VStack(spacing: 2) {
            Slider(value: Binding(get: { now }, set: { dragged = $0 }), in: 0...max(length, 1)) { editing in
                guard !editing, let to = dragged else { return }
                seek(to)
                dragged = nil
            }
            .tint(Theme.gold)
            .accessibilityLabel(L.t("player_position"))
            .accessibilityValue(L.f("player_position_of", clock(now), clock(length)))
            HStack {
                Text(clock(now))
                Spacer()
                Text(clock(length))
            }
            .font(.caption.monospacedDigit())
            .foregroundColor(Theme.textMuted)
            .accessibilityHidden(true)
        }
    }
}

struct RoundButton: View {
    let icon: String
    let label: String
    var size: CGFloat = 26
    var on = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundColor(on ? Theme.gold : Theme.textPrimary)
                .frame(minWidth: 48, minHeight: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
