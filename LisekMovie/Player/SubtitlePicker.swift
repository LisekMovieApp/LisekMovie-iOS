import AVFoundation

/// The subtitles of the video that plays: which there are, which is on, and how it is shown.
/// - In an HLS stream, and inside a file the player reads itself: the player shows them.
/// - A file next to a video that is played as it is: read here, drawn over the picture.
/// - Pictures (PGS, VobSub): the server burns them in, so the stream starts again.
@MainActor
final class SubtitlePicker: ObservableObject {
    private enum Choice: Equatable { case automatic, off, track(String) }

    @Published private(set) var tracks: [SubtitleTrack] = []
    /// The track that is on.
    @Published private(set) var current: String?
    /// The line drawn over the picture now.
    @Published private(set) var line: String?

    /// Starts the stream again with `requested`.
    var restart: (() -> Void)?

    /// The language of subtitles picked last, on this phone.
    static let languageKey = "subtitle_language"

    private let api: ApiClient
    private let player: AVPlayer
    private var choice = Choice.automatic
    private var itemId: String?
    private var cues: [Cue] = []
    private var clock: Any?
    private var work: Task<Void, Never>?
    /// The track the server was asked for: burnt in, or made part of the stream.
    private(set) var requested: String?

    init(api: ApiClient, player: AVPlayer) {
        self.api = api
        self.player = player
    }

    /// Another video is asked for: nothing picked for the last one goes with it.
    func forget() {
        choice = .automatic
        requested = nil
        itemId = nil
    }

    /// A stream starts. The choice stays while the same video starts again.
    func begin(_ response: StartResponse) {
        if itemId != response.itemId {
            forget()
            itemId = response.itemId
        }
        clear()
        tracks = response.subtitleTracks ?? []
        current = response.subtitleDelivery == "burn_in" ? response.selectedSubtitle : nil
    }

    /// The player can show the stream: what was picked is turned on.
    func ready(_ item: AVPlayerItem) {
        guard current == nil else { return }
        switch choice {
        case .automatic:
            let last = UserDefaults.standard.string(forKey: Self.languageKey)
            if let track = SubtitleTrack.automatic(tracks, language: last, app: L.language) {
                show(track, item, asked: false)
            } else {
                adopt(item)
            }
        case .off: hide(item)
        case .track(let id): if let track = tracks.first(where: { $0.id == id }) { show(track, item, asked: true) }
        }
    }

    /// The viewer's choice; nil: none.
    func pick(_ track: SubtitleTrack?) {
        let wasForced = tracks.first { $0.id == current }?.isForced == true
        choice = track.map { .track($0.id) } ?? .off
        if let track {
            if !track.isForced, let language = TrackLanguage.code(track.language) {
                UserDefaults.standard.set(language, forKey: Self.languageKey)
            }
        } else if !wasForced {
            UserDefaults.standard.removeObject(forKey: Self.languageKey)
        }
        let image = track?.isImage == true
        if image || requested != nil {
            // Into the picture, or out of it again.
            guard requested != track?.id else { return }
            requested = image ? track?.id : nil
            restart?()
        } else if let item = player.currentItem, item.status == .readyToPlay {
            clear()
            if let track { show(track, item, asked: true) } else { hide(item) }
        }
    }

    func clear() {
        work?.cancel()
        if let clock { player.removeTimeObserver(clock) }
        clock = nil
        cues = []
        line = nil
        current = nil
    }

    // MARK: Showing

    private func show(_ track: SubtitleTrack, _ item: AVPlayerItem, asked: Bool) {
        current = track.id
        work?.cancel()
        work = Task { [weak self] in
            guard let self else { return }
            let group = try? await item.asset.loadMediaSelectionGroup(for: .legible)
            guard !Task.isCancelled, self.player.currentItem === item else { return }
            if let path = track.url, let url = self.api.absolute(path) {
                if let group { item.select(nil, in: group) }
                let data = await self.api.picture(url)
                guard !Task.isCancelled, self.player.currentItem === item else { return }
                self.draw(Cue.parse(String(decoding: data ?? Data(), as: UTF8.self)))
                if self.cues.isEmpty { self.current = nil }
            } else if let group, let option = Self.option(track, self.tracks, group) {
                item.select(option, in: group)
            } else if asked, self.requested != track.id {
                // The player does not know it: the server puts it into the stream.
                self.requested = track.id
                self.restart?()
            } else {
                self.current = nil
            }
        }
    }

    private func hide(_ item: AVPlayerItem) {
        current = nil
        work = Task {
            guard let group = try? await item.asset.loadMediaSelectionGroup(for: .legible), !Task.isCancelled else { return }
            item.select(nil, in: group)
        }
    }

    /// Nothing picked here: the phone's own settings (captions for the hard of hearing) may
    /// have turned some on.
    private func adopt(_ item: AVPlayerItem) {
        work = Task { [weak self] in
            guard let group = try? await item.asset.loadMediaSelectionGroup(for: .legible), !Task.isCancelled, let self,
                  let on = item.currentMediaSelection.selectedMediaOption(in: group) else { return }
            self.current = self.tracks.first { Self.option($0, self.tracks, group) == on }?.id
        }
    }

    private static func option(_ track: SubtitleTrack, _ tracks: [SubtitleTrack], _ group: AVMediaSelectionGroup) -> AVMediaSelectionOption? {
        let options = AVMediaSelectionGroup.playableMediaSelectionOptions(from: group.options)
        let inside = tracks.contains { $0.hlsRendition != nil }
            ? tracks.filter { $0.hlsRendition != nil }.sorted { ($0.hlsRendition ?? 0) < ($1.hlsRendition ?? 0) }
            : tracks.filter { $0.external != true && !$0.isImage }
        let facts = options.map {
            SubtitleOption(language: $0.extendedLanguageTag, forced: $0.hasMediaCharacteristic(.containsOnlyForcedSubtitles))
        }
        return SubtitleOption.index(of: track, in: inside, facts).map { options[$0] }
    }

    private func draw(_ found: [Cue]) {
        cues = found
        guard !found.isEmpty else { return }
        clock = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self, self.clock != nil else { return }
                let now = Cue.text(self.cues, at: time.seconds)
                if self.line != now { self.line = now }
            }
        }
    }
}
