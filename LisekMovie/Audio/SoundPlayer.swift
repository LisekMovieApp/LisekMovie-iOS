import AVFoundation
import UIKit

/// Plays one sound after another in the background: what the music and the audiobook
/// player share.
@MainActor
class SoundPlayer: ObservableObject {
    let api: ApiClient
    let player = AVPlayer()

    @Published private(set) var playing = false
    @Published private(set) var buffering = false
    /// Place in the current file, in seconds.
    @Published private(set) var inside: Double = 0
    @Published private(set) var failed = false

    /// The viewer wants it to play; while it buffers it does not yet.
    private(set) var wanted = false
    var rate: Float = 1

    private var loader: SoundLoader?
    /// Where the current stream starts in its file (converted ones opened in the middle).
    private var offset: Double = 0
    private var source: ((Double) -> SoundSource)?
    private var arrived: Double = 0
    private var observers: [NSKeyValueObservation] = []
    private var itemObservers: [NSObjectProtocol] = []
    private var itemStatus: NSKeyValueObservation?
    private var interruptions: NSObjectProtocol?
    private var clockObserver: Any?

    init(api: ApiClient) {
        self.api = api
        player.allowsExternalPlayback = false
        observers.append(player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.statusChanged() }
        })
        clockObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 2), queue: .main) { [weak self] _ in
            Task { @MainActor in self?.clock() }
        }
        interruptions = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            // A phone call: goes on afterwards when the system says so.
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let ended = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.ended.rawValue
            guard ended, AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) else { return }
            Task { @MainActor in
                guard let self, self.wanted, self.player.currentItem != nil else { return }
                self.player.playImmediately(atRate: self.rate)
            }
        }
    }

    // MARK: For subclasses

    /// It started or stopped playing.
    func playingChanged() {}
    /// Twice a second while something is open.
    func clockTicked() {}
    /// The file played to its end.
    func fileEnded() {}

    /// Opens a file at `seconds`. `make` gives the address to start at a place of it;
    /// for files sent as they are the place is always 0.
    func open(at seconds: Double, play: Bool, converted: Bool, _ make: @escaping (Double) -> SoundSource) {
        closeItem()
        source = make
        offset = converted ? max(seconds, 0) : 0
        inside = max(seconds, 0)
        failed = false
        let loader = SoundLoader(api, make(offset))
        self.loader = loader
        let item = AVPlayerItem(asset: loader.asset)
        // Voices keep their pitch at other speeds.
        item.audioTimePitchAlgorithm = .timeDomain
        itemStatus = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let broken = item.status == .failed
            Task { @MainActor in
                guard let self, broken, self.player.currentItem === item else { return }
                self.broke()
            }
        }
        for name in [Notification.Name.AVPlayerItemDidPlayToEndTime, .AVPlayerItemFailedToPlayToEndTime] {
            itemObservers.append(NotificationCenter.default.addObserver(forName: name, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.player.currentItem === item else { return }
                    if name == .AVPlayerItemDidPlayToEndTime { self.ended() } else { self.broke() }
                }
            })
        }
        player.replaceCurrentItem(with: item)
        if !converted, seconds > 0.5 { player.seek(to: Self.time(seconds), toleranceBefore: .zero, toleranceAfter: .zero) }
        play ? start() : stopPlaying()
    }

    func start() {
        // Not two sounds at once: a video in the small window ends.
        VideoViewController.floating?.finish()
        guard player.currentItem != nil else { return }
        wanted = true
        try? AVAudioSession.sharedInstance().setActive(true)
        player.playImmediately(atRate: rate)
        statusChanged()
    }

    func stopPlaying() {
        wanted = false
        player.pause()
        statusChanged()
    }

    /// Goes to `seconds` of the current file.
    func move(to seconds: Double) {
        guard let source else { return }
        let target = max(seconds, 0)
        inside = target
        let converted = source(0).convertedSeconds != nil
        // What the server has not converted yet is asked for from there.
        if converted, target < offset || target > offset + arrived {
            open(at: target, play: wanted, converted: true, source)
        } else {
            player.seek(to: Self.time(target - offset), toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    func closeItem() {
        itemStatus = nil
        for observer in itemObservers { NotificationCenter.default.removeObserver(observer) }
        itemObservers = []
        player.replaceCurrentItem(with: nil)
        loader?.close()
        loader = nil
        source = nil
        arrived = 0
        inside = 0
    }

    private static func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 1000) }

    private func statusChanged() {
        let now = player.timeControlStatus != .paused && player.currentItem != nil
        let waits = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
        if buffering != waits { buffering = waits }
        guard now != playing else { return }
        playing = now
        playingChanged()
    }

    private func clock() {
        guard player.currentItem != nil else { return }
        let s = player.currentTime().seconds
        if s.isFinite { inside = offset + max(s, 0) }
        if source?(0).convertedSeconds != nil {
            loader?.converted { [weak self] seconds in Task { @MainActor in self?.arrived = seconds } }
        }
        clockTicked()
    }

    private func ended() {
        // The next file is opened now; the system would put the app to sleep in the silence.
        let task = UIApplication.shared.beginBackgroundTask()
        fileEnded()
        Task {
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    private func broke() {
        failed = true
        stopPlaying()
    }
}
