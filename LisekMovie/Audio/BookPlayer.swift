import SwiftUI

/// When listening stops by itself.
enum SleepTimer: Equatable {
    case at(Date)
    case endOfChapter
}

/// The audiobook player: one book, its files one after another. Saves the place and speed
/// every 30 s, on pause, after a jump and when it closes.
@MainActor
final class BookPlayer: SoundPlayer, Playback {
    static let back = 15.0
    static let forward = 30.0

    @Published private(set) var detail: AudiobookDetail?
    @Published private(set) var speed = 1.0
    @Published private(set) var finished = false
    @Published private(set) var sleep: SleepTimer?
    @Published private(set) var cover: UIImage?
    private var file = 0
    private var lastSave = Date()
    /// The end of the chapter the sleep timer waits for.
    private var sleepAt = 0.0
    private var covers: Task<Void, Never>?

    var active: Bool { detail != nil }
    /// Place in the whole book.
    var position: Double {
        guard let detail else { return 0 }
        if finished { return detail.duration }
        return (detail.files.indices.contains(file) ? detail.files[file].start : 0) + inside
    }

    func isOpen(_ id: String) -> Bool { detail?.book.id == id }

    /// Starts a book, at `seconds` or where the listener stopped.
    func play(_ book: AudiobookDetail, at seconds: Double? = nil) {
        guard !book.files.isEmpty else { return }
        if detail != nil { save() }
        NowPlaying.shared.begin(self, isVideo: false)
        detail = book
        let range = BookSpeed.range
        speed = min(max(book.book.speed ?? 1, range.lowerBound), range.upperBound)
        rate = Float(speed)
        sleep = nil
        load(at: seconds ?? book.resumeAt, play: true)
        describe(book.book)
    }

    private func load(at seconds: Double, play: Bool) {
        guard let detail, let (n, inside) = detail.locate(seconds) else { return }
        let part = detail.files[n]
        guard let url = api.absolute(part.streamPath) else { return }
        file = n
        finished = false
        let converted = part.native == false
        open(at: inside, play: play, converted: converted) { start in
            guard converted else { return SoundSource(url: url) }
            let from = start > 0.5 ? URL(string: url.absoluteString + String(format: "?start=%.1f", start)) : nil
            return SoundSource(url: from ?? url, convertedSeconds: max(part.length - start, 1))
        }
    }

    private func describe(_ book: Audiobook) {
        cover = nil
        let show = { [weak self] in
            guard let self else { return }
            NowPlaying.shared.describe(self, title: book.title ?? "", subtitle: book.author, picture: self.cover)
        }
        show()
        covers?.cancel()
        guard let url = api.absolute(book.coverPath) else { return }
        covers = Task {
            let picture = await api.artwork(url, target: ArtworkTarget(size: CGSize(width: 600, height: 600), scale: 1, fill: true))
            guard !Task.isCancelled, let picture, isOpen(book.id) else { return }
            cover = picture
            show()
        }
    }

    // MARK: Playback

    var canControl: Bool { active }
    var isPlaying: Bool { playing }
    var canSeek: Bool { true }
    var currentSeconds: Double { position }
    var lengthSeconds: Double { detail?.duration ?? 0 }
    var jump: Double? { Self.forward }

    func resume() {
        if finished {
            load(at: 0, play: true)
        } else if failed {
            load(at: position, play: true)
        } else {
            start()
        }
    }

    func pause() { stopPlaying() }

    func seek(to seconds: Double) {
        guard let detail else { return }
        let target = min(max(seconds, 0), max(detail.duration - 1, 0))
        guard let (n, inside) = detail.locate(target) else { return }
        if n == file, !finished, !failed { move(to: inside) } else { load(at: target, play: wanted) }
        if sleep == .endOfChapter { sleepAt = detail.chapterEnd(at: target) }
        save(at: target)
        NowPlaying.shared.refresh(self)
    }

    func nextTrack() {
        if let detail, let next = detail.chapters.first(where: { $0.startSeconds > position + 0.5 }) { seek(to: next.startSeconds) }
    }

    func previousTrack() {
        if let detail { seek(to: detail.previousChapter(from: position)) }
    }

    func setSpeed(_ value: Double) {
        speed = value
        rate = Float(value)
        if playing { player.rate = rate }
        save()
        NowPlaying.shared.refresh(self)
    }

    func setSleep(_ timer: SleepTimer?) {
        sleep = timer
        if timer == .endOfChapter, let detail { sleepAt = detail.chapterEnd(at: position) }
    }

    /// Saves the place and closes the book.
    func stop() {
        guard active else { return }
        save()
        covers?.cancel()
        detail = nil
        cover = nil
        sleep = nil
        closeItem()
        stopPlaying()
        NowPlaying.shared.end(self)
    }

    override func fileEnded() {
        guard let detail else { return }
        if file + 1 < detail.files.count {
            let sleeps = sleep == .endOfChapter && sleepAt <= detail.files[file + 1].start + 1
            load(at: detail.files[file + 1].start, play: !sleeps)
            if sleeps { sleep = nil }
        } else {
            finished = true
            sleep = nil
            stopPlaying()
            send(AudiobookProgress(positionSeconds: detail.duration, finished: true, speed: speed))
        }
    }

    override func playingChanged() {
        if !playing, active, !finished { save() }
        NowPlaying.shared.refresh(self)
    }

    override func clockTicked() {
        guard playing else { return }
        switch sleep {
        case .at(let time)? where time <= Date(): fallAsleep()
        case .endOfChapter? where position >= sleepAt - 0.3: fallAsleep()
        default: break
        }
        if Date().timeIntervalSince(lastSave) >= 30 { save() }
    }

    private func fallAsleep() {
        sleep = nil
        stopPlaying()
    }

    // MARK: Server

    private func save(at place: Double? = nil) {
        send(AudiobookProgress(positionSeconds: place ?? position, speed: speed))
    }

    private func send(_ progress: AudiobookProgress) {
        guard let id = detail?.book.id else { return }
        lastSave = Date()
        // Not tied to the screen: the last place arrives after the book closed.
        Task { [api] in try? await api.audiobookProgress(id, progress) }
    }

    func addBookmark() async throws {
        guard let id = detail?.book.id else { return }
        let new = try await api.addBookmark(id, at: position)
        guard isOpen(id) else { return }
        detail?.bookmarks.append(new)
        detail?.bookmarks.sort { $0.positionSeconds < $1.positionSeconds }
    }

    func delete(_ bookmark: Bookmark) async throws {
        try await api.deleteBookmark(bookmark.id)
        detail?.bookmarks.removeAll { $0.id == bookmark.id }
    }
}
