import AVFoundation

/// A video on the player screen: from the server (`PlaybackController`), a downloaded file
/// (`OfflinePlayback`) or live television (`LivePlayback`). Holds the player and what the
/// controls show.
@MainActor
class VideoPlayback: ObservableObject, Playback {
    let player = AVPlayer()

    @Published var title = ""
    /// Second line: the programme on air.
    @Published var subtitle: String?
    @Published var seconds: Double = 0
    @Published private(set) var playing = false
    @Published private(set) var waiting = true
    /// Text over the picture: reconnecting, a notice, the statistics.
    @Published private(set) var overlay: String?

    /// Called when playback cannot start or fails; the screen closes with this message.
    var onFail: (@MainActor (String?) -> Void)?
    /// Called when the video ended and there is nothing next, or it was stopped.
    var onFinish: (@MainActor () -> Void)?
    /// Called with the id of every video that starts.
    var onItem: (@MainActor (String) -> Void)?

    /// The current item plays, or is paused by the viewer.
    var started = false { didSet { updateWaiting() } }
    /// Nothing plays and nothing is coming, though the screen stays.
    var halted = false { didSet { updateWaiting() } }
    private(set) var closed = false
    private var statusObserver: NSKeyValueObservation?
    private var clockObserver: Any?

    init() {
        player.allowsExternalPlayback = true
        statusObserver = player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            let status = p.timeControlStatus
            Task { @MainActor in
                guard let self, self.player.timeControlStatus == status else { return }
                self.statusChanged(status)
                self.playing = status != .paused
                self.updateWaiting()
                NowPlaying.shared.refresh(self)
            }
        }
        clockObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 2), queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.started else { return }
                self.seconds = self.currentSeconds
            }
        }
        NowPlaying.shared.begin(self, isVideo: true)
    }

    /// The player started, stopped or waits for data.
    func statusChanged(_ status: AVPlayer.TimeControlStatus) {}

    private func updateWaiting() {
        waiting = !halted && (!started || player.timeControlStatus == .waitingToPlayAtSpecifiedRate)
    }

    func showOverlay(_ text: String?) {
        if overlay != text { overlay = text }
    }

    /// The screen closed.
    func close() {
        guard !closed else { return }
        closed = true
        player.pause()
        player.replaceCurrentItem(with: nil)
        statusObserver = nil
        if let clockObserver { player.removeTimeObserver(clockObserver) }
        clockObserver = nil
        NowPlaying.shared.end(self)
    }

    // MARK: Playback

    var canControl: Bool { started }
    var isPlaying: Bool { player.timeControlStatus != .paused }
    var canSeek: Bool { true }
    var jump: Double? { 10 }
    /// Word next to the title: live.
    var badge: String? { nil }
    /// There is something else to turn to with the previous and next buttons.
    var canSwitch: Bool { false }
    func nextTrack() {}
    func previousTrack() {}

    var currentSeconds: Double {
        let s = player.currentTime().seconds
        return s.isFinite ? max(s, 0) : 0
    }

    var lengthSeconds: Double {
        let d = player.currentItem?.duration.seconds ?? .nan
        return d.isFinite && d > 0 ? d : 0
    }

    func resume() { if canControl { player.play() } }
    func pause() { if canControl { player.pause() } }

    func seek(to seconds: Double) {
        guard canControl, canSeek else { return }
        move(to: seconds)
    }

    func move(to seconds: Double) {
        self.seconds = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func stop() { onFinish?() }
}
