import AVFoundation
import UIKit

/// A downloaded video, played without the server. Its place is kept on the phone.
@MainActor
final class OfflinePlayback: VideoPlayback {
    private let downloads: Downloads
    private let id: String
    private var notes: [NSObjectProtocol] = []
    private var status: NSKeyValueObservation?
    private var saving: Task<Void, Never>?
    private var ended = false

    init(_ downloads: Downloads, _ download: Download, startOver: Bool) {
        self.downloads = downloads
        id = download.id
        super.init()
        title = [download.seriesTitle, download.line].compactMap { $0 }.joined(separator: " · ")
        let item = AVPlayerItem(url: downloads.files.video(download))
        let start = startOver ? 0 : download.positionSeconds
        status = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let status = item.status
            Task { @MainActor in
                guard let self, !self.closed else { return }
                switch status {
                case .readyToPlay where !self.started:
                    self.started = true
                    if start > 1 { self.seek(to: start) }
                    self.player.play()
                case .failed: self.onFail?(nil)
                default: break
                }
            }
        }
        notes.append(NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.ended = true
                self.onFinish?()
            }
        })
        player.replaceCurrentItem(with: item)
        let picture = UIImage(contentsOfFile: downloads.files.poster(download).path)
        NowPlaying.shared.describe(self, title: title, picture: picture)
        saving = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard let self, !Task.isCancelled else { return }
                if self.playing { self.save() }
            }
        }
    }

    private func save() {
        guard started else { return }
        downloads.savePosition(id, currentSeconds, length: lengthSeconds, ended: ended)
    }

    override func close() {
        guard !closed else { return }
        saving?.cancel()
        save()
        status = nil
        for note in notes { NotificationCenter.default.removeObserver(note) }
        super.close()
        let downloads = self.downloads
        Task { await downloads.sync() }
        NotificationCenter.default.post(name: .lisekPlaybackEnded, object: nil)
    }
}

extension PlayerPresenter {
    static func play(_ app: AppModel, _ download: Download, startOver: Bool = false) {
        _ = present(app, OfflinePlayback(.shared, download, startOver: startOver))
    }
}
