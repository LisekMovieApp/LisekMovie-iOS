import SwiftUI

/// The music player: a queue that plays on while the viewer looks around or leaves the app.
/// Reports every 30 s, on pause and at the end of a track, as the other clients do.
@MainActor
final class MusicPlayer: SoundPlayer, Playback {
    @Published private(set) var queue = TrackQueue()
    /// Likes changed here, by track id; lists show these over their own.
    @Published private(set) var likes: [String: Bool] = [:]
    @Published private(set) var cover: UIImage?
    private var lastBeat = Date()
    private var covers: Task<Void, Never>?

    var current: Track? { queue.current }
    var active: Bool { current != nil }

    func isLiked(_ track: Track) -> Bool { likes[track.id] ?? track.liked ?? false }

    // MARK: Queue

    func play(_ tracks: [Track], at index: Int = 0, shuffled: Bool = false) {
        guard !tracks.isEmpty else { return }
        leave()
        NowPlaying.shared.begin(self, isVideo: false)
        queue.replace(tracks, at: shuffled ? Int.random(in: tracks.indices) : index, shuffled: shuffled)
        load()
    }

    func enqueue(_ tracks: [Track]) {
        guard active else { return play(tracks) }
        queue.append(tracks)
    }

    func playNext(_ tracks: [Track]) {
        guard active else { return play(tracks) }
        queue.insertNext(tracks)
    }

    func remove(at index: Int) {
        if index == queue.index { leave() }
        guard queue.remove(at: index) else { return }
        queue.isEmpty ? stop() : load(play: wanted)
    }

    func jump(to index: Int) {
        leave()
        queue.jump(to: index)
        load()
    }

    func toggleShuffle() { queue.shuffle(!queue.shuffled) }

    func cycleRepeat() {
        let all = RepeatMode.allCases
        queue.repeating = all[((all.firstIndex(of: queue.repeating) ?? 0) + 1) % all.count]
    }

    private func load(play: Bool = true) {
        guard let track = current, let url = api.absolute(track.streamPath) else { return }
        let converted = track.native == false
        open(at: 0, play: play, converted: converted) { start in
            guard converted else { return SoundSource(url: url) }
            let from = start > 0.5 ? URL(string: url.absoluteString + String(format: "?start=%.1f", start)) : nil
            return SoundSource(url: from ?? url, convertedSeconds: max((track.durationSeconds ?? 0) - start, 1))
        }
        describe(track)
    }

    private func describe(_ track: Track) {
        cover = nil
        let show = { [weak self] in
            guard let self else { return }
            NowPlaying.shared.describe(self, title: track.title ?? "", subtitle: track.artist, picture: self.cover)
        }
        show()
        covers?.cancel()
        guard let url = api.absolute(track.coverPath) else { return }
        covers = Task {
            let picture = await api.artwork(url, target: ArtworkTarget(size: CGSize(width: 600, height: 600), scale: 1, fill: true))
            guard !Task.isCancelled, let picture, current?.id == track.id else { return }
            cover = picture
            show()
        }
    }

    // MARK: Playback

    var canControl: Bool { active }
    var isPlaying: Bool { playing }
    var canSeek: Bool { true }
    var currentSeconds: Double { inside }
    var lengthSeconds: Double { current?.durationSeconds ?? 0 }
    var jump: Double? { nil }

    func resume() {
        // After an error or at the end of the queue: from the start of the track.
        if failed || player.currentItem == nil { load() } else { start() }
    }

    func pause() { stopPlaying() }

    func seek(to seconds: Double) {
        move(to: lengthSeconds > 1 ? min(seconds, lengthSeconds - 1) : seconds)
        NowPlaying.shared.refresh(self)
    }

    func nextTrack() {
        var after = queue
        guard after.advance(finished: false) else { return }
        leave()
        queue = after
        load()
    }

    /// Like other players: the start of the track, or the one before within its first seconds.
    func previousTrack() {
        var before = queue
        guard inside <= 3, before.back() else { return seek(to: 0) }
        leave()
        queue = before
        load()
    }

    /// Stops and empties the queue.
    func stop() {
        leave()
        covers?.cancel()
        closeItem()
        stopPlaying()
        cover = nil
        queue = TrackQueue()
        NowPlaying.shared.end(self)
    }

    override func fileEnded() {
        beat(at: lengthSeconds > 0 ? lengthSeconds : inside, playing: false, ended: true)
        if queue.advance(finished: true) {
            load()
        } else {
            closeItem()
            stopPlaying()
            NowPlaying.shared.refresh(self)
        }
    }

    override func playingChanged() {
        if player.currentItem != nil { beat(at: inside, playing: playing, ended: false) }
        NowPlaying.shared.refresh(self)
    }

    override func clockTicked() {
        if playing, Date().timeIntervalSince(lastBeat) >= 30 { beat(at: inside, playing: true, ended: false) }
    }

    // MARK: Server

    /// The track is left before its end.
    private func leave() {
        if player.currentItem != nil { beat(at: inside, playing: false, ended: true) }
    }

    private func beat(at position: Double, playing: Bool, ended: Bool) {
        guard let track = current else { return }
        lastBeat = Date()
        let beat = ListeningBeat(subjectId: track.id, positionSeconds: position, durationSeconds: track.durationSeconds, playing: playing, ended: ended)
        Task { [api] in try? await api.listening(beat) }
    }

    func like(_ track: Track, _ liked: Bool) async throws {
        try await api.like(track.id, liked)
        likes[track.id] = liked
    }
}
