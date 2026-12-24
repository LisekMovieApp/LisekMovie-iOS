import MediaPlayer
import UIKit

/// Something that plays: the video on the screen, music or an audiobook. The lock screen,
/// headphones and the administrator's remote control all act on it.
@MainActor
protocol Playback: AnyObject {
    /// Something is loaded that can be paused and resumed.
    var canControl: Bool { get }
    var isPlaying: Bool { get }
    /// False for live television.
    var canSeek: Bool { get }
    var currentSeconds: Double { get }
    /// 0 when unknown.
    var lengthSeconds: Double { get }
    /// Seconds the lock screen's jump buttons move by; nil: previous and next track instead.
    var jump: Double? { get }
    /// 1: normal.
    var speed: Double { get }

    func resume()
    func pause()
    func seek(to seconds: Double)
    /// Ends it and closes its screen.
    func stop()
    func nextTrack()
    func previousTrack()
}

extension Playback {
    var jump: Double? { 10 }
    var speed: Double { 1 }
    func nextTrack() {}
    func previousTrack() {}

    func skip(_ seconds: Double) {
        let end = lengthSeconds > 0 ? lengthSeconds : .greatestFiniteMagnitude
        seek(to: min(max(currentSeconds + seconds, 0), end))
    }
}

/// What plays now, and what the lock screen shows about it.
@MainActor
final class NowPlaying {
    static let shared = NowPlaying()

    /// The open video; it comes before music that waits behind it.
    private(set) weak var video: Playback?
    /// Music or an audiobook.
    private(set) weak var audio: Playback?
    var current: Playback? { video ?? audio }

    private var info: [String: Any] = [:]
    private weak var described: Playback?

    private init() {
        let commands = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (Playback, MPRemoteCommandEvent) -> Void) {
            command.addTarget { [weak self] event in
                Task { @MainActor in
                    guard let playback = self?.current else { return }
                    action(playback, event)
                }
                return .success
            }
        }
        on(commands.playCommand) { p, _ in p.resume() }
        on(commands.pauseCommand) { p, _ in p.pause() }
        on(commands.togglePlayPauseCommand) { p, _ in p.isPlaying ? p.pause() : p.resume() }
        on(commands.nextTrackCommand) { p, _ in p.nextTrack() }
        on(commands.previousTrackCommand) { p, _ in p.previousTrack() }
        on(commands.skipForwardCommand) { p, _ in p.skip(p.jump ?? 10) }
        on(commands.skipBackwardCommand) { p, _ in p.skip(-(p.jump ?? 10)) }
        on(commands.changePlaybackPositionCommand) { p, event in
            if let event = event as? MPChangePlaybackPositionCommandEvent, p.canSeek { p.seek(to: event.positionTime) }
        }
    }

    /// `playback` starts; a video pauses the music, other audio replaces it.
    func begin(_ playback: Playback, isVideo: Bool) {
        if isVideo {
            audio?.pause()
            video = playback
        } else {
            if let audio, audio !== playback { audio.stop() }
            audio = playback
        }
    }

    func end(_ playback: Playback) {
        if video === playback { video = nil }
        if audio === playback { audio = nil }
        if described === playback {
            described = nil
            info = [:]
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        }
        if let audio { refresh(audio) }
    }

    /// Title and picture on the lock screen.
    func describe(_ playback: Playback, title: String, subtitle: String? = nil, picture: UIImage? = nil) {
        guard playback === current else { return }
        described = playback
        info = [MPMediaItemPropertyTitle: title]
        info[MPMediaItemPropertyArtist] = subtitle
        if let picture {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: picture.size) { _ in picture }
        }
        let commands = MPRemoteCommandCenter.shared()
        let jump = playback.jump
        commands.skipForwardCommand.isEnabled = jump != nil && playback.canSeek
        commands.skipBackwardCommand.isEnabled = jump != nil && playback.canSeek
        commands.nextTrackCommand.isEnabled = jump == nil
        commands.previousTrackCommand.isEnabled = jump == nil
        commands.changePlaybackPositionCommand.isEnabled = playback.canSeek
        if let jump {
            commands.skipForwardCommand.preferredIntervals = [NSNumber(value: jump)]
            commands.skipBackwardCommand.preferredIntervals = [NSNumber(value: jump)]
        }
        refresh(playback)
    }

    /// Position and speed after a change: the system counts on from there.
    func refresh(_ playback: Playback) {
        guard playback === described else { return }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = playback.currentSeconds
        info[MPNowPlayingInfoPropertyPlaybackRate] = playback.isPlaying ? playback.speed : 0.0
        info[MPNowPlayingInfoPropertyIsLiveStream] = !playback.canSeek
        info[MPMediaItemPropertyPlaybackDuration] = playback.lengthSeconds > 0 ? playback.lengthSeconds : nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
