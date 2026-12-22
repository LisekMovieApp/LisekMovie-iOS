import AVFoundation
import AVKit
import SwiftUI

/// The app's own controls over a video: with previews on the seek bar, which the system's
/// player screen cannot show.
struct PlayerControls: View {
    @ObservedObject var controller: VideoPlayback
    @ObservedObject var previews: TrickplayImages
    let close: () -> Void
    let fill: (Bool) -> Void
    /// Puts the video in a small window over other apps; nil where the device cannot.
    var float: (() -> Void)?

    @State private var visible = true
    @State private var filled = false
    /// Where the finger is on the seek bar, in seconds.
    @State private var scrubbing: Double?
    @State private var hide: Task<Void, Never>?
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        ZStack {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { toggle() }
                .accessibilityHidden(true)
            if let playback = controller as? PlaybackController {
                SubtitleLine(picker: playback.subtitles, raised: visible || voiceOver)
            }
            if visible || voiceOver {
                controls.transition(.opacity)
            }
            if controller.waiting {
                ProgressView().scaleEffect(1.6).tint(.white).allowsHitTesting(false)
                    .accessibilityLabel(L.t("loading"))
            }
            if let text = controller.overlay { overlay(text) }
        }
        .onAppear { hideSoon() }
        .onChange(of: controller.playing) { _ in hideSoon() }
    }

    private var controls: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea().allowsHitTesting(false)
            HStack(spacing: 48) {
                if controller.canSwitch {
                    button("backward.end.fill", L.t("live_prev"), size: 28) { controller.previousTrack() }
                }
                if controller.canSeek {
                    button("gobackward.10", L.t("player_back"), size: 30) { controller.skip(-10) }
                }
                button(controller.playing ? "pause.fill" : "play.fill", L.t(controller.playing ? "player_pause" : "player_play"), size: 44) {
                    controller.playing ? controller.pause() : controller.resume()
                }
                .opacity(controller.waiting ? 0 : 1)
                if controller.canSeek {
                    button("goforward.10", L.t("player_forward"), size: 30) { controller.skip(10) }
                }
                if controller.canSwitch {
                    button("forward.end.fill", L.t("live_next"), size: 28) { controller.nextTrack() }
                }
            }
            VStack {
                top
                Spacer()
                if controller.canSeek { bottom }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private var top: some View {
        HStack(spacing: 8) {
            button("xmark", L.t("close"), size: 20, action: close)
            if let badge = controller.badge {
                Text(badge).font(.caption.weight(.bold)).foregroundColor(Theme.gold)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(controller.title).font(.headline).foregroundColor(.white).lineLimit(1)
                if let subtitle = controller.subtitle {
                    Text(subtitle).font(.caption).foregroundColor(.white.opacity(0.8)).lineLimit(1)
                }
            }
            Spacer()
            if let playback = controller as? PlaybackController {
                if let link = playback.room?.link {
                    ShareLink(item: link) {
                        Image(systemName: "person.2.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(Theme.gold)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel(L.t("together_send"))
                }
                ServerTracksMenu(controller: playback, subtitles: playback.subtitles)
            } else {
                TracksMenu(player: controller.player)
            }
            RoutePicker().frame(width: 44, height: 44)
            if let float { button("pip.enter", L.t("player_pip"), size: 18, action: float) }
            button(filled ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", L.t("player_fill"), size: 18) {
                filled.toggle()
                fill(filled)
            }
        }
    }

    private var bottom: some View {
        HStack(spacing: 12) {
            time(scrubbing ?? controller.seconds)
            SeekBar(
                position: scrubbing ?? controller.seconds,
                length: controller.lengthSeconds,
                previews: previews,
                scrubbing: $scrubbing,
                seek: { controller.seek(to: $0) }
            )
            time(controller.lengthSeconds)
        }
        .onChange(of: scrubbing) { _ in hideSoon() }
    }

    private func time(_ seconds: Double) -> some View {
        Text(clock(seconds)).font(.caption.monospacedDigit()).foregroundColor(.white).accessibilityHidden(true)
    }

    private func overlay(_ text: String) -> some View {
        Text(text)
            .font(.subheadline.weight(.medium))
            .foregroundColor(.white)
            .padding(12)
            .background(Color.black.opacity(0.8))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.top, 60)
            .padding(.leading, 16)
            .allowsHitTesting(false)
    }

    private func button(_ icon: String, _ label: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button {
            action()
            hideSoon()
        } label: {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundColor(.white)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    private func toggle() {
        withAnimation(.easeOut(duration: 0.2)) { visible.toggle() }
        hideSoon()
    }

    /// The controls go away a few seconds after the last touch, while the video plays.
    private func hideSoon() {
        hide?.cancel()
        guard visible else { return }
        hide = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled, controller.playing, scrubbing == nil else { return }
            withAnimation(.easeOut(duration: 0.3)) { visible = false }
        }
    }
}

/// `1:02:03`, or `2:03` below an hour.
func clock(_ seconds: Double) -> String {
    let s = seconds.isFinite ? Int(max(seconds, 0)) : 0
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

/// Position in the video; a preview of the picture follows the finger.
private struct SeekBar: View {
    let position: Double
    let length: Double
    @ObservedObject var previews: TrickplayImages
    @Binding var scrubbing: Double?
    let seek: (Double) -> Void

    private let previewWidth: CGFloat = 160

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let part = length > 0 ? min(max(position / length, 0), 1) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.3)).frame(height: 4)
                Capsule().fill(Theme.gold).frame(width: width * part, height: 4)
                Circle().fill(Theme.gold)
                    .frame(width: scrubbing == nil ? 14 : 20, height: scrubbing == nil ? 14 : 20)
                    .offset(x: width * part - (scrubbing == nil ? 7 : 10))
            }
            .frame(height: geo.size.height)
            .contentShape(Rectangle())
            .overlay(alignment: .bottomLeading) {
                if let at = scrubbing {
                    preview(at).offset(x: min(max(width * part - previewWidth / 2, 0), max(width - previewWidth, 0)), y: -40)
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard length > 0 else { return }
                        scrubbing = min(max(drag.location.x / width, 0), 1) * length
                    }
                    .onEnded { _ in
                        if let at = scrubbing { seek(at) }
                        scrubbing = nil
                    }
            )
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel(L.t("player_position"))
        .accessibilityValue(L.f("player_position_of", clock(position), clock(length)))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: seek(min(position + 30, length))
            case .decrement: seek(max(position - 30, 0))
            @unknown default: break
            }
        }
    }

    private func preview(_ at: Double) -> some View {
        VStack(spacing: 4) {
            if let ratio = previews.ratio {
                ZStack {
                    Theme.surface
                    if let picture = previews.frame(at: at) {
                        Image(uiImage: picture).resizable()
                    }
                }
                .frame(width: previewWidth, height: previewWidth / ratio)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.4)))
            }
            Text(clock(at))
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundColor(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.black.opacity(0.8))
                .clipShape(Capsule())
        }
        .frame(width: previewWidth)
        .allowsHitTesting(false)
    }
}

/// Subtitles of a file next to the video, over the picture.
private struct SubtitleLine: View {
    @ObservedObject var picker: SubtitlePicker
    /// The controls are there: higher, above the seek bar.
    let raised: Bool

    var body: some View {
        if let line = picker.line {
            Text(line)
                .font(.title3.weight(.medium))
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .multilineTextAlignment(.center)
                .foregroundColor(.white)
                .shadow(color: .black, radius: 2)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.45))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .padding(.horizontal, 24)
                .padding(.bottom, raised ? 64 : 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .allowsHitTesting(false)
        }
    }
}

private func tracksIcon() -> some View {
    Image(systemName: "captions.bubble")
        .font(.system(size: 20, weight: .semibold))
        .foregroundColor(.white)
        .frame(minWidth: 44, minHeight: 44)
}

private func trackChoice(_ name: String, on: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        if on { Label(name, systemImage: "checkmark") } else { Text(name) }
    }
}

/// The sound tracks and subtitles of a file on the server, also those next to it.
private struct ServerTracksMenu: View {
    @ObservedObject var controller: PlaybackController
    @ObservedObject var subtitles: SubtitlePicker

    var body: some View {
        if controller.audioTracks.count > 1 || !subtitles.tracks.isEmpty {
            Menu {
                if controller.audioTracks.count > 1 {
                    Section(L.t("player_audio")) {
                        ForEach(controller.audioTracks) { track in
                            trackChoice(track.label(in: L.language), on: track.index == controller.audioIndex) { controller.pickAudio(track.index) }
                        }
                    }
                }
                if !subtitles.tracks.isEmpty {
                    Section(L.t("player_subtitles")) {
                        trackChoice(L.t("player_subtitles_off"), on: subtitles.current == nil) { subtitles.pick(nil) }
                        ForEach(subtitles.tracks) { track in
                            trackChoice(track.label(in: L.language, forcedWord: L.t("player_subtitles_forced")), on: track.id == subtitles.current) {
                                subtitles.pick(track)
                            }
                        }
                    }
                }
            } label: {
                tracksIcon()
            }
            .accessibilityLabel(L.t("player_tracks"))
            // A stream that starts takes no other choice.
            .disabled(controller.waiting)
        }
    }
}

/// The sound tracks and subtitles in a file on the phone or a channel.
private struct TracksMenu: View {
    let player: AVPlayer
    @State private var sound: AVMediaSelectionGroup?
    @State private var subtitles: AVMediaSelectionGroup?
    /// Bumped after a choice: the marks are read from the player.
    @State private var chosen = 0

    var body: some View {
        Group {
            if (sound?.options.count ?? 0) > 1 || !(subtitles?.options.isEmpty ?? true) {
                Menu {
                    if let sound, sound.options.count > 1 { choices(L.t("player_audio"), sound) }
                    if let subtitles, !subtitles.options.isEmpty { choices(L.t("player_subtitles"), subtitles) }
                } label: {
                    tracksIcon()
                }
                .accessibilityLabel(L.t("player_tracks"))
                .id(chosen)
            }
        }
        .onReceive(player.publisher(for: \.currentItem?.status).receive(on: DispatchQueue.main)) { status in
            guard status == .readyToPlay, let asset = player.currentItem?.asset else {
                sound = nil
                subtitles = nil
                return
            }
            Task {
                sound = try? await asset.loadMediaSelectionGroup(for: .audible)
                subtitles = try? await asset.loadMediaSelectionGroup(for: .legible)
            }
        }
    }

    private func choices(_ title: String, _ group: AVMediaSelectionGroup) -> some View {
        let options = AVMediaSelectionGroup.playableMediaSelectionOptions(from: group.options)
        let now = player.currentItem?.currentMediaSelection.selectedMediaOption(in: group)
        return Section(title) {
            if group.allowsEmptySelection {
                trackChoice(L.t("player_subtitles_off"), on: now == nil) { select(nil, group) }
            }
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                trackChoice(option.displayName, on: option == now) { select(option, group) }
            }
        }
    }

    private func select(_ option: AVMediaSelectionOption?, _ group: AVMediaSelectionGroup) {
        player.currentItem?.select(option, in: group)
        chosen += 1
    }
}

/// AirPlay.
private struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = UIColor(Theme.gold)
        view.prioritizesVideoDevices = true
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
