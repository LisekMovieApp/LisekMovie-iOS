import AVFoundation

/// Live television: one channel at a time, with the others of the list a tap away.
@MainActor
final class LivePlayback: VideoPlayback {
    /// The server ends a stream nobody has asked for in 45 s: after a longer pause it starts anew.
    private static let longPause: TimeInterval = 30

    private let api: ApiClient
    private let channels: [LiveChannel]
    private var index: Int
    private var session: (LiveSession, own: Bool)?
    private var tuning: Task<Void, Never>?
    private var status: NSKeyValueObservation?
    private var notes: [NSObjectProtocol] = []
    private var transcode = false
    private var tunedAt = Date.distantPast
    private var pausedAt: Date?

    private var channel: LiveChannel { channels[index] }

    /// `channels` is not empty.
    init(_ api: ApiClient, _ channels: [LiveChannel], _ index: Int) {
        self.api = api
        self.channels = channels
        self.index = index
        super.init()
    }

    override var badge: String? { L.t("live_badge") }
    override var canSeek: Bool { false }
    override var lengthSeconds: Double { 0 }
    override var jump: Double? { nil }
    override var canSwitch: Bool { channels.count > 1 }
    override func nextTrack() { move(1) }
    override func previousTrack() { move(-1) }

    private func move(_ step: Int) {
        guard canSwitch, !closed else { return }
        index = (index + step + channels.count) % channels.count
        transcode = false
        tune()
    }

    func tune() {
        tuning?.cancel()
        stopSession()
        clearItem()
        started = false
        halted = false
        pausedAt = nil
        tunedAt = Date()
        title = channel.title
        subtitle = channel.now?.title.map { L.t("live_now") + ": " + $0 } ?? L.t("live_no_guide")
        showOverlay(L.f("live_tuning", channel.name ?? ""))
        NowPlaying.shared.describe(self, title: title, subtitle: channel.now?.title)
        let (channel, transcode, api) = (self.channel, self.transcode, self.api)
        tuning = Task { [weak self] in
            do {
                let new = try await api.playLive(channel, transcode: transcode)
                guard let self, !Task.isCancelled, !self.closed else {
                    // Another channel was chosen meanwhile.
                    Task.detached { await api.stopLive(new, own: channel.own) }
                    return
                }
                self.session = (new, channel.own)
                self.play(new)
            } catch {
                guard let self, !Task.isCancelled, !self.closed else { return }
                self.fail(error)
            }
        }
    }

    private func play(_ session: LiveSession) {
        guard let url = api.absolute(session.streamUrl) else { return fail(nil) }
        let item = AVPlayerItem(url: url)
        status = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let status = item.status
            Task { @MainActor in
                guard let self, self.player.currentItem === item, !self.closed else { return }
                switch status {
                case .readyToPlay where !self.started:
                    self.started = true
                    self.showOverlay(nil)
                    self.player.play()
                case .failed: self.broke()
                default: break
                }
            }
        }
        for name in [Notification.Name.AVPlayerItemFailedToPlayToEndTime, .AVPlayerItemDidPlayToEndTime] {
            notes.append(NotificationCenter.default.addObserver(forName: name, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.player.currentItem === item, !self.closed else { return }
                    self.broke()
                }
            })
        }
        player.replaceCurrentItem(with: item)
    }

    /// The stream ended or cannot be played: once more, IPTV with the server converting it.
    private func broke() {
        if started, Date().timeIntervalSince(tunedAt) > 20 {
            tune()
        } else if !channel.own, !transcode {
            transcode = true
            tune()
        } else {
            fail(nil)
        }
    }

    private func fail(_ error: Error?) {
        let message = L.t(LiveChannel.problem(error))
        guard canSwitch else {
            onFail?(message)
            return
        }
        // The screen stays: another channel may work.
        stopSession()
        clearItem()
        started = false
        halted = true
        showOverlay(message)
    }

    override func statusChanged(_ status: AVPlayer.TimeControlStatus) {
        if status == .paused {
            if started, pausedAt == nil { pausedAt = Date() }
        } else {
            pausedAt = nil
        }
    }

    override func resume() {
        if halted || pausedAt.map({ Date().timeIntervalSince($0) > Self.longPause }) == true {
            tune()
        } else {
            super.resume()
        }
    }

    private func clearItem() {
        status = nil
        for note in notes { NotificationCenter.default.removeObserver(note) }
        notes = []
        player.replaceCurrentItem(with: nil)
    }

    private func stopSession() {
        guard let (old, own) = session else { return }
        session = nil
        // Not tied to the screen: sent also while it closes.
        Task { [api] in await api.stopLive(old, own: own) }
    }

    override func close() {
        guard !closed else { return }
        tuning?.cancel()
        stopSession()
        clearItem()
        super.close()
    }
}

extension PlayerPresenter {
    static func play(_ app: AppModel, _ channels: [LiveChannel], at index: Int) {
        guard channels.indices.contains(index) else { return }
        let playback = LivePlayback(app.api, channels, index)
        if present(app, playback) { playback.tune() }
    }
}
