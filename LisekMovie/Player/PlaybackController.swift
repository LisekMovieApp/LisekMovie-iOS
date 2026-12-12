import AVFoundation
import AVKit
import UIKit

/// One playback (LisekMovie-Desktop docs/SERVER_API.md §6): start a server session,
/// play its `stream_url` (the file, or HLS when the server transcodes), report
/// `play` / `pause` / `seek`, a heartbeat while playing, and `ended` / `stop`.
/// At the end of an episode the next one starts by itself.
@MainActor
final class PlaybackController: NSObject {
    let player = AVPlayer()
    private let api: ApiClient
    private var session: StartResponse?
    private var heartbeatSeconds: UInt64 = 10
    private var heartbeat: Task<Void, Never>?
    private var observations: [NSKeyValueObservation] = []
    private var notes: [NSObjectProtocol] = []
    private var started = false
    private var closed = false

    /// Called when playback cannot start or fails; the screen closes.
    var onFail: (@MainActor () -> Void)?
    /// Called when the last item ended and there is nothing next.
    var onFinish: (@MainActor () -> Void)?

    init(api: ApiClient) {
        self.api = api
        super.init()
        player.allowsExternalPlayback = true
        observations.append(player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            let status = p.timeControlStatus
            Task { @MainActor in self?.statusChanged(status) }
        })
    }

    func start(itemId: String, startOver: Bool) {
        Task {
            let response: StartResponse
            do {
                response = try await api.startPlayback(itemId, StartRequest(
                    client: Capabilities.detect(),
                    startPositionSeconds: startOver ? 0 : nil
                ))
            } catch {
                onFail?()
                return
            }
            guard !closed else {
                report("stop", for: response, position: response.positionSeconds ?? 0)
                return
            }
            play(response)
        }
    }

    private func play(_ response: StartResponse) {
        guard let url = api.absolute(response.streamUrl) else { onFail?(); return }
        session = response
        started = false
        clearItemObservers()

        let item = AVPlayerItem(url: url)
        item.externalMetadata = [Self.metadata(.commonIdentifierTitle, response.title ?? "")]
        let resumeAt = response.positionSeconds ?? 0

        observations.append(item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let status = item.status
            Task { @MainActor in self?.itemStatusChanged(status, resumeAt: resumeAt) }
        })
        let center = NotificationCenter.default
        notes.append(center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.ended() }
        })
        notes.append(center.addObserver(forName: AVPlayerItem.timeJumpedNotification, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.started else { return }
                self.report("seek")
            }
        })
        notes.append(center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.onFail?() }
        })
        player.replaceCurrentItem(with: item)
        startHeartbeat()
    }

    private func itemStatusChanged(_ status: AVPlayerItem.Status, resumeAt: Double) {
        switch status {
        case .readyToPlay:
            guard !started else { return }
            if resumeAt > 1 {
                player.seek(to: CMTime(seconds: resumeAt, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                    Task { @MainActor in self?.begin() }
                }
            } else {
                begin()
            }
        case .failed:
            onFail?()
        default:
            break
        }
    }

    private func begin() {
        started = true
        player.play()
    }

    private func statusChanged(_ status: AVPlayer.TimeControlStatus) {
        guard started else { return }
        switch status {
        case .playing: report("play")
        case .paused: report("pause")
        default: break
        }
    }

    // MARK: Reports

    private var position: Double {
        let s = player.currentTime().seconds
        return s.isFinite ? max(s, 0) : 0
    }

    private var duration: Double {
        let d = player.currentItem?.duration.seconds ?? .nan
        return d.isFinite && d > 0 ? d : (session?.durationSeconds ?? 0)
    }

    /// Sends one report; the answer sets the heartbeat interval.
    private func report(_ event: String) {
        guard let s = session else { return }
        report(event, for: s, position: position)
    }

    private func report(_ event: String, for s: StartResponse, position: Double) {
        let progress = PlaybackProgress(
            sessionId: s.sessionId,
            positionSeconds: position,
            durationSeconds: duration > 0 ? duration : (s.durationSeconds ?? 0),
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
        report("ended")
        session = nil
        heartbeat?.cancel()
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
    func close() {
        guard !closed else { return }
        closed = true
        heartbeat?.cancel()
        if session != nil { report("stop") }
        session = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        clearItemObservers()
        observations.removeAll()
        NotificationCenter.default.post(name: .lisekPlaybackEnded, object: nil)
    }

    private func clearItemObservers() {
        for note in notes { NotificationCenter.default.removeObserver(note) }
        notes.removeAll()
        // Keep the player's own observer (the first one).
        if observations.count > 1 { observations.removeSubrange(1...) }
    }

    private static func metadata(_ id: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = id
        item.value = value as NSString
        item.extendedLanguageTag = "und"
        return item.copy() as! AVMetadataItem
    }
}

/// The system player screen; closing it ends the playback.
final class LisekPlayerViewController: AVPlayerViewController {
    var controller: PlaybackController?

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
        guard let top = topViewController() else { return }
        let controller = PlaybackController(api: app.api)
        let vc = LisekPlayerViewController()
        vc.controller = controller
        vc.player = controller.player
        vc.modalPresentationStyle = .fullScreen
        // Picture in Picture closes this screen, which ends the playback: off in v0.1.
        vc.allowsPictureInPicturePlayback = false
        controller.onFail = { [weak vc, weak app] in
            vc?.dismiss(animated: true)
            app?.alert = L.t("player_failed")
        }
        controller.onFinish = { [weak vc] in vc?.dismiss(animated: true) }
        top.present(vc, animated: true)
        controller.start(itemId: itemId, startOver: startOver)
    }

    private static func topViewController() -> UIViewController? {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}
