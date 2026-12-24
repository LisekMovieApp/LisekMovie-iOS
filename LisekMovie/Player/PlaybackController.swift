import AVFoundation
import AVKit
import Combine
import UIKit

/// One playback (LisekMovie-Desktop docs/SERVER_API.md §6): start a server session,
/// play its `stream_url` (the file, or HLS when the server transcodes), report
/// `play` / `pause` / `seek`, a heartbeat while playing, and `ended` / `stop`.
/// At the end of an episode the next one starts by itself.
@MainActor
final class PlaybackController: VideoPlayback {
    private let api: ApiClient
    private var session: StartResponse?
    private var heartbeatSeconds: UInt64 = 10
    private var heartbeat: Task<Void, Never>?
    private var observations: [NSKeyValueObservation] = []
    private var notes: [NSObjectProtocol] = []

    /// The last session and where it was, to start again after the stream broke.
    private var lastSession: StartResponse?
    private var lastPosition: Double = 0
    private var reconnecting: Task<Void, Never>?
    /// Highest picture asked from the server; lowered after stalls.
    var maxHeight: Int?
    private var lowered = false
    /// The server gave no lower quality of this video: no more tries.
    private(set) var originalOnly = false
    /// Stalls: when recent ones began, the one going on, and when buffering is expected.
    private var stalls: [Date] = []
    private var stallSince: Date?
    private var settledFrom = Date() { didSet { settling = true } }
    /// The picture is not back yet after a start or a seek: no reason to lower the quality.
    private var settling = true
    private var monitor: Task<Void, Never>?

    private var notice: (text: String, until: Date)?

    private(set) lazy var subtitles = SubtitlePicker(api: api, player: player)
    /// The sound tracks of the file, and the one that plays.
    @Published private(set) var audioTracks: [AudioTrack] = []
    @Published private(set) var audioIndex: Int?
    /// The one the viewer picked for this video.
    private var pickedAudio: Int?

    init(api: ApiClient) {
        self.api = api
        super.init()
        subtitles.restart = { [weak self] in self?.startAgain() }
    }

    /// Watching together; nil: alone, and nothing below acts differently.
    private(set) var room: WatchTogether?

    func join(_ code: String) { room = WatchTogether(code, api, self) }

    /// `at`: from here instead of the saved place.
    func start(itemId: String, startOver: Bool, at: Double? = nil) {
        subtitles.forget()
        pickedAudio = nil
        originalOnly = false
        Task {
            let response: StartResponse
            do {
                response = try await open(itemId, at: at ?? (startOver ? 0 : nil))
            } catch {
                onFail?((error as? ApiError)?.userMessage)
                return
            }
            guard !closed else {
                report("stop", for: response, position: response.positionSeconds ?? 0)
                return
            }
            play(response)
        }
    }

    /// Starts a server session. The original, when the server may not convert a file this large.
    func open(_ itemId: String, at: Double?) async throws -> StartResponse {
        do {
            return try await api.startPlayback(itemId, request(startAt: at))
        } catch let e as ApiError where e.code == "transcode_limit_exceeded" && maxHeight != nil {
            playOriginal()
            return try await api.startPlayback(itemId, request(startAt: at))
        }
    }

    /// No lower quality of this video: the original from now on.
    private func playOriginal() {
        maxHeight = nil
        lowered = false
        originalOnly = true
        showNotice(L.t("player_original_only"))
    }

    private func request(startAt: Double?) -> StartRequest {
        StartRequest(
            client: Capabilities.detect(),
            startPositionSeconds: startAt,
            audioStreamIndex: pickedAudio,
            subtitle: subtitles.requested,
            maxHeight: maxHeight,
            maxBitrateKbps: maxHeight.map { Self.bitrate(forHeight: $0) }
        )
    }

    private static func bitrate(forHeight height: Int) -> Int {
        height >= 1080 ? 8_000 : height >= 720 ? 4_000 : 2_000
    }

    private func play(_ response: StartResponse) {
        guard let url = api.absolute(response.streamUrl) else { onFail?(nil); return }
        lastSession = response
        lastPosition = response.positionSeconds ?? 0
        settledFrom = Date()
        stallSince = nil
        startMonitor()
        session = response
        started = false
        clearItemObservers()
        subtitles.begin(response)
        audioTracks = response.audioTracks ?? []
        audioIndex = pickedAudio ?? response.selectedAudioStreamIndex ?? audioTracks.first { $0.isDefault == true }?.index

        let item = AVPlayerItem(url: url)
        item.externalMetadata = [Self.metadata(.commonIdentifierTitle, response.title ?? "")]
        let resumeAt = response.positionSeconds ?? 0
        title = response.title ?? ""
        seconds = resumeAt
        onItem?(response.itemId)
        NowPlaying.shared.describe(self, title: title)

        observations.append(item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let status = item.status
            Task { @MainActor in
                guard let self, self.player.currentItem === item, !self.closed else { return }
                self.itemStatusChanged(status, resumeAt: resumeAt)
            }
        })
        let center = NotificationCenter.default
        notes.append(center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.player.currentItem === item, !self.closed else { return }
                self.ended()
            }
        })
        notes.append(center.addObserver(forName: AVPlayerItem.timeJumpedNotification, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.started, self.player.currentItem === item, !self.closed else { return }
                self.lastPosition = self.position
                self.settledFrom = Date()
                self.stallSince = nil
                self.report("seek")
                NowPlaying.shared.refresh(self)
            }
        })
        // A stream from the server that breaks is brought back, not given up.
        notes.append(center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.player.currentItem === item, self.session != nil, !self.closed else { return }
                self.beginReconnect()
            }
        })
        notes.append(center.addObserver(forName: .AVPlayerItemPlaybackStalled, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.player.currentItem === item, !self.closed else { return }
                self.stalled()
            }
        })
        heartbeat?.cancel()
        player.replaceCurrentItem(with: item)
    }

    private func itemStatusChanged(_ status: AVPlayerItem.Status, resumeAt: Double) {
        switch status {
        case .readyToPlay:
            guard !started else { return }
            if let item = player.currentItem { subtitles.ready(item) }
            if resumeAt > 1 {
                let item = player.currentItem
                // An interrupted seek (completed == false) still starts playback:
                // nothing else would, and the viewer would wait for the watchdog.
                player.seek(to: CMTime(seconds: resumeAt, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                    Task { @MainActor in
                        guard let self, self.player.currentItem === item else { return }
                        self.begin()
                    }
                }
            } else {
                begin()
            }
        case .failed where !started && lowered && session != nil:
            // The lower quality does not play at all (seen with E-AC-3 sound).
            playOriginal()
            startAgain()
        case .failed:
            if started || lastSession != nil && reconnecting != nil { beginReconnect() } else { onFail?(nil) }
        default:
            break
        }
    }

    private func begin() {
        guard !closed, session != nil else { return }
        started = true
        if let follower = room?.follower {
            // A room says whether the video plays, and from where.
            if follower.opening() { player.play() }
            follower.ready()
        } else {
            player.play()
        }
        NowPlaying.shared.refresh(self)
    }

    override func seek(to seconds: Double) {
        super.seek(to: seconds)
        if canControl { room?.follower.moved(to: seconds) }
    }

    private func tellRoom(_ status: AVPlayer.TimeControlStatus) {
        guard let follower = room?.follower else { return }
        // The end of the film is nobody's pause.
        if status == .paused, lengthSeconds > 0, position > lengthSeconds - 1 { return }
        follower.playingChanged(status != .paused)
        if status == .playing { follower.ready() }
    }

    override func statusChanged(_ status: AVPlayer.TimeControlStatus) {
        guard started, !closed, session != nil else { return }
        tellRoom(status)
        switch status {
        case .playing:
            stallSince = nil
            settling = false
            report("play")
            startHeartbeat()
            if monitor == nil { startMonitor() }
        case .paused:
            heartbeat?.cancel()
            stallSince = nil
            report("pause")
        case .waitingToPlayAtSpecifiedRate:
            heartbeat?.cancel()
            if monitor == nil { startMonitor() }
            if player.reasonForWaitingToPlay == .toMinimizeStalls { stalled() }
        @unknown default: break
        }
    }

    // MARK: Getting a broken stream back

    /// The stream broke (network, WireGuard, server restart): start again where it stopped.
    private func beginReconnect() {
        guard reconnecting == nil, !closed, let old = session ?? lastSession else { return }
        let at = max(lastPosition, position)
        heartbeat?.cancel()
        report("stop", for: old, position: at)
        session = nil
        started = false
        stallSince = nil
        stalls.removeAll()
        player.pause()
        reconnecting = Task { [weak self] in
            guard let self else { return }
            for attempt in 1...Self.reconnectAttempts {
                self.showOverlay(L.t("player_reconnecting") + "\n" + L.f("player_reconnect_attempt", attempt, Self.reconnectAttempts))
                let wait = Self.reconnectDelays[min(attempt - 1, Self.reconnectDelays.count - 1)]
                try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
                if Task.isCancelled || self.closed { return }
                do {
                    let response = try await self.open(old.itemId, at: at)
                    guard !Task.isCancelled, !self.closed else {
                        self.report("stop", for: response, position: response.positionSeconds ?? at)
                        return
                    }
                    self.reconnecting = nil
                    self.showOverlay(nil)
                    self.play(response)
                    self.showNotice(L.t(self.originalOnly ? "player_original_only" : "player_reconnected"))
                    return
                } catch let e as ApiError where e.isTemporary {
                    continue
                } catch {
                    self.reconnecting = nil
                    self.onFail?((error as? ApiError)?.userMessage)
                    return
                }
            }
            self.reconnecting = nil
            self.onFail?(LastFailure.shared.error?.userMessage)
        }
    }

    private func stalled() {
        guard started, stallSince == nil, Date().timeIntervalSince(settledFrom) >= 4 else { return }
        let now = Date()
        stallSince = now
        stalls = stalls.filter { now.timeIntervalSince($0) < 120 } + (settling ? [] : [now])
    }

    /// Once a second: keeps the position, acts on stalls, shows the overlay.
    private func startMonitor() {
        monitor?.cancel()
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !self.closed, !Task.isCancelled else { return }
                self.tick()
                // Resume on the next player state change. Keep the timer for
                // statistics, a fading notice or a pending recovery.
                if self.started && self.player.timeControlStatus == .paused &&
                    self.reconnecting == nil && self.notice == nil && self.stallSince == nil &&
                    !UserDefaults.standard.bool(forKey: Self.statsKey) {
                    self.monitor = nil
                    return
                }
            }
        }
    }

    private func tick() {
        if started, player.timeControlStatus == .playing {
            lastPosition = position
            if Date().timeIntervalSince(settledFrom) >= 4 { settling = false }
        }
        if started, player.timeControlStatus == .waitingToPlayAtSpecifiedRate { stalled() }
        if !started, session != nil, reconnecting == nil, Date().timeIntervalSince(settledFrom) >= 30 {
            beginReconnect()
            return
        }
        stalls = stalls.filter { Date().timeIntervalSince($0) < 120 }
        if let since = stallSince, reconnecting == nil {
            let stalledFor = Date().timeIntervalSince(since)
            if stalledFor >= 30 {
                beginReconnect()
                return
            }
            if stalls.count >= 3 || (stalledFor >= 8 && !settling) { lowerQuality() }
        }
        guard reconnecting == nil else { return }
        if let n = notice, n.until > Date() {
            showOverlay(n.text)
        } else if UserDefaults.standard.bool(forKey: Self.statsKey) {
            showOverlay(statsText())
        } else {
            notice = nil
            showOverlay(nil)
        }
    }

    func showNotice(_ text: String) {
        notice = (text, Date().addingTimeInterval(6))
        showOverlay(text)
    }

    /// One step down (1080p, 720p, 480p) after stalls.
    private func lowerQuality() {
        guard let s = session, !originalOnly else { return }
        let current = maxHeight ?? s.sourceHeight ?? 2160
        guard let next = [1080, 720, 480].first(where: { $0 < current }) else { return }
        maxHeight = next
        lowered = true
        showNotice(L.f("player_quality_lowered", "\(next)p"))
        startAgain()
    }

    /// Another sound track: the server makes a stream with it.
    func pickAudio(_ index: Int) {
        guard index != audioIndex else { return }
        pickedAudio = index
        audioIndex = index
        startAgain()
    }

    /// The same video from the same place, as `request` asks for it now.
    private func startAgain() {
        guard let s = session, !closed else { return }
        let at = started ? position : max(lastPosition, position)
        heartbeat?.cancel()
        report("stop", for: s, position: at)
        session = nil
        started = false
        stallSince = nil
        stalls.removeAll()
        Task {
            guard let response = try? await open(s.itemId, at: at) else {
                if !closed { beginReconnectAfterFailedRestart(s, at) }
                return
            }
            if !closed { play(response) } else { report("stop", for: response, position: response.positionSeconds ?? at) }
        }
    }

    private func beginReconnectAfterFailedRestart(_ s: StartResponse, _ at: Double) {
        lastSession = s
        lastPosition = at
        beginReconnect()
    }

    nonisolated static let statsKey = "player_stats"
    private static let reconnectDelays: [UInt64] = [1, 2, 4, 8, 15, 30]
    private static let reconnectAttempts = 14

    /// Playback statistics: what the server sends and how the phone plays it.
    private func statsText() -> String {
        var lines = [L.t("stats_title")]
        if let s = session {
            let mode: String
            switch s.mode {
            case "direct_play": mode = L.t("stats_direct")
            case "remux": mode = L.t("stats_remux")
            default: mode = L.t("stats_transcode")
            }
            let reasons = (s.reasons ?? []).joined(separator: ", ")
            lines.append(L.t("stats_mode") + ": " + mode + (reasons.isEmpty ? "" : " (\(reasons))"))
            if let d = s.delivered {
                var sent = "\(d.videoCodec ?? "?") \(d.width ?? 0)×\(d.height ?? 0)"
                if d.toneMapped == true { sent += " · HDR→SDR" }
                if let a = d.audioCodec { sent += " · \(a)" + (d.audioChannels.map { " \($0) ch" } ?? "") }
                lines.append(L.t("stats_sent") + ": " + sent)
            }
        }
        let quality = maxHeight.map { "\($0)p" } ?? L.t("quality_original")
        lines.append(L.t("stats_quality") + ": " + quality + (lowered ? " (\(L.t("stats_lowered")))" : ""))
        if let item = player.currentItem {
            let size = item.presentationSize
            if size.width > 0 { lines.append(L.t("stats_video") + ": \(Int(size.width))×\(Int(size.height))") }
            if let event = item.accessLog()?.events.last {
                if event.indicatedBitrate > 0 {
                    lines.append(L.t("stats_bitrate") + String(format: ": %.1f Mb/s", event.indicatedBitrate / 1e6))
                }
                if event.observedBitrate > 0 {
                    lines.append(L.t("stats_network") + String(format: ": %.1f Mb/s", event.observedBitrate / 1e6))
                }
                lines.append(L.t("stats_dropped") + ": \(max(event.numberOfDroppedVideoFrames, 0))")
            }
            let buffered = item.loadedTimeRanges.map(\.timeRangeValue).first { $0.containsTime(item.currentTime()) }
            if let range = buffered {
                let ahead = CMTimeGetSeconds(CMTimeRangeGetEnd(range)) - CMTimeGetSeconds(item.currentTime())
                lines.append(L.t("stats_buffer") + String(format: ": %.1f s", max(ahead, 0)))
            }
        }
        lines.append(L.t("stats_stalls") + ": \(stalls.count)")
        return lines.joined(separator: "\n")
    }

    // MARK: Reports

    private var position: Double { currentSeconds }

    override var lengthSeconds: Double {
        let d = super.lengthSeconds
        return d > 0 ? d : (session?.durationSeconds ?? 0)
    }

    override var canControl: Bool { started && session != nil }

    /// Sends one report; the answer sets the heartbeat interval.
    private func report(_ event: String) {
        guard let s = session else { return }
        // Before the first picture the player is at 0; reporting that would lose the saved place.
        report(event, for: s, position: started ? position : lastPosition)
    }

    private func report(_ event: String, for s: StartResponse, position: Double) {
        let progress = PlaybackProgress(
            sessionId: s.sessionId,
            positionSeconds: position,
            durationSeconds: lengthSeconds > 0 ? lengthSeconds : (s.durationSeconds ?? 0),
            paused: player.timeControlStatus != .playing,
            event: event
        )
        let api = self.api
        // Not tied to the screen: a final `stop` still arrives after it closes.
        Task.detached {
            guard let ack = try? await api.reportProgress(progress) else { return }
            if let next = ack.nextReportSeconds, next > 0 {
                await MainActor.run { [weak self] in self?.heartbeatSeconds = UInt64(min(max(next, 5), 60)) }
            }
        }
    }

    private func startHeartbeat() {
        heartbeat?.cancel()
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                let seconds = self?.heartbeatSeconds ?? 10
                try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
                guard let self, !Task.isCancelled else { return }
                if self.player.timeControlStatus == .playing { self.report("heartbeat") }
            }
        }
    }

    /// End of the video: report `ended`, then play the next episode when there is one.
    private func ended() {
        guard let finished = session else { return }
        // Ended long before the end: the connection broke, the film did not end.
        let expectedDuration = finished.durationSeconds.flatMap { $0 > 0 ? $0 : nil } ?? lengthSeconds
        if expectedDuration > 0, max(lastPosition, position) + 30 < expectedDuration {
            beginReconnect()
            return
        }
        report("ended")
        session = nil
        heartbeat?.cancel()
        // A room plays one film or episode.
        if room != nil {
            onFinish?()
            return
        }
        Task {
            let next = try? await api.nextEpisode(finished.itemId)
            guard !closed else { return }
            if let id = next?.id {
                start(itemId: id, startOver: true)
            } else {
                onFinish?()
            }
        }
    }

    /// The screen closed: final `stop` ends the server session (and stops a transcode).
    override func close() {
        guard !closed else { return }
        heartbeat?.cancel()
        monitor?.cancel()
        reconnecting?.cancel()
        room?.leave()
        if session != nil { report("stop") }
        clearItemObservers()
        subtitles.clear()
        super.close()
        session = nil
        NotificationCenter.default.post(name: .lisekPlaybackEnded, object: nil)
    }

    private func clearItemObservers() {
        for note in notes { NotificationCenter.default.removeObserver(note) }
        notes.removeAll()
        observations.removeAll()
    }

    private static func metadata(_ id: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = id
        item.value = value as NSString
        item.extendedLanguageTag = "und"
        return item.copy() as! AVMetadataItem
    }
}

extension PlaybackController: FollowingPlayer {
    var isOpen: Bool { canControl }
    var isGoing: Bool { isPlaying }
    var place: Double { currentSeconds }
    var length: Double { lengthSeconds }

    /// Moves the player without telling the room.
    func follow(to seconds: Double) { move(to: seconds) }
    func follow(playing: Bool) { playing ? player.play() : player.pause() }
}

/// The system player screen; closing it ends the playback.
final class LisekPlayerViewController: AVPlayerViewController {
    var controller: VideoPlayback?
    var overlayText: AnyCancellable?

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil {
            controller?.close()
            controller = nil
        }
    }
}

/// Opens the player over the whole app.
@MainActor
enum PlayerPresenter {
    static func play(_ app: AppModel, itemId: String, startOver: Bool = false) {
        let playback = PlaybackController(api: app.api)
        guard present(app, playback) else { return }
        playback.start(itemId: itemId, startOver: startOver)
    }

    /// Opens the player screen for `playback`.
    /// `own`: in the app's own player also when the system's is chosen in the settings.
    static func present(_ app: AppModel, _ playback: VideoPlayback, own: Bool = false) -> Bool {
        // One video at a time: the one in the small window makes room.
        VideoViewController.floating?.finish()
        guard let top = topViewController() else { return false }
        let vc: UIViewController
        if !own, UserDefaults.standard.bool(forKey: systemPlayerKey) {
            vc = systemPlayer(playback)
        } else {
            let previews = TrickplayImages(api: app.api)
            playback.onItem = { [weak previews] in previews?.load($0) }
            vc = VideoViewController(playback, previews: previews)
        }
        let close = { @MainActor [weak vc] () -> Void in
            if let vc = vc as? VideoViewController { vc.finish() } else { vc?.dismiss(animated: true) }
        }
        playback.onFail = { [weak app] message in
            close()
            app?.alert = message ?? L.t("player_failed")
        }
        playback.onFinish = close
        top.present(vc, animated: true)
        return true
    }

    /// Setting: the system's player screen instead of the app's own (no seek previews).
    static let systemPlayerKey = "system_player"

    private static func systemPlayer(_ controller: VideoPlayback) -> UIViewController {
        let vc = LisekPlayerViewController()
        vc.controller = controller
        vc.updatesNowPlayingInfoCenter = false
        vc.player = controller.player
        vc.modalPresentationStyle = .fullScreen
        // Picture in picture closes this screen, which ends the playback: only the own player has it.
        vc.allowsPictureInPicturePlayback = false
        // Reconnecting, notices and the statistics, over the picture.
        let label = UILabel()
        label.numberOfLines = 0
        label.textColor = .white
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.backgroundColor = UIColor(white: 0.08, alpha: 0.85)
        label.layer.cornerRadius = 10
        label.layer.masksToBounds = true
        label.isHidden = true
        label.translatesAutoresizingMaskIntoConstraints = false
        if let overlay = vc.contentOverlayView {
            overlay.addSubview(label)
            NSLayoutConstraint.activate([
                label.topAnchor.constraint(equalTo: overlay.safeAreaLayoutGuide.topAnchor, constant: 56),
                label.leadingAnchor.constraint(equalTo: overlay.safeAreaLayoutGuide.leadingAnchor, constant: 16),
                label.trailingAnchor.constraint(lessThanOrEqualTo: overlay.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            ])
        }
        vc.overlayText = controller.$overlay.sink { [weak label] text in
            guard let label else { return }
            label.isHidden = text == nil
            // Padding inside the box.
            label.text = text.map { "\n  " + $0.replacingOccurrences(of: "\n", with: "  \n  ") + "  \n" }
        }
        return vc
    }

    static func topViewController() -> UIViewController? {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}
