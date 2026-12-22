import ImageIO
import UIKit

/// Seek-bar previews of one video: sheets of small pictures, fetched in order after the
/// video opened. Sheets stay compressed; only the one being looked at is decoded.
@MainActor
final class TrickplayImages: ObservableObject {
    /// Changes when a sheet arrives, so a preview shows up while the finger is still down.
    @Published private var arrived = 0
    private let api: ApiClient
    private var itemId: String?
    private var manifest: TrickplayManifest?
    private var sheets: [Int: Data] = [:]
    private var decoded: (sheet: Int, image: CGImage)?
    private var decoding: Int?
    private var loading: Task<Void, Never>?

    init(api: ApiClient) { self.api = api }

    /// Starts loading the previews of `id`, once per video.
    func load(_ id: String) {
        guard id != itemId else { return }
        clear()
        itemId = id
        loading = Task { [weak self, api] in
            guard let manifest = try? await api.trickplay(id), !Task.isCancelled else { return }
            self?.manifest = manifest
            // In order: the start of the film is the most likely place to look around first.
            for (n, path) in (manifest.sheets ?? []).enumerated() {
                guard let url = api.absolute(path), let data = await api.picture(url) else { continue }
                guard !Task.isCancelled, let self else { return }
                self.sheets[n] = data
                self.arrived += 1
            }
        }
    }

    func clear() {
        loading?.cancel()
        itemId = nil
        manifest = nil
        sheets = [:]
        decoded = nil
        decoding = nil
    }

    /// Width ÷ height of the previews; nil when this video has none.
    var ratio: CGFloat? {
        guard let w = manifest?.width, let h = manifest?.height, w > 0, h > 0 else { return nil }
        return CGFloat(w) / CGFloat(h)
    }

    /// The picture at `seconds`; nil while its sheet is on the way.
    func frame(at seconds: Double) -> UIImage? {
        guard let tile = manifest?.tile(at: seconds) else { return nil }
        guard let decoded, decoded.sheet == tile.sheet else {
            decode(tile.sheet)
            return nil
        }
        let place = CGRect(x: tile.x, y: tile.y, width: tile.width, height: tile.height)
        return decoded.image.cropping(to: place).map { UIImage(cgImage: $0) }
    }

    private func decode(_ sheet: Int) {
        guard decoding != sheet, let data = sheets[sheet], let id = itemId else { return }
        decoding = sheet
        Task { [weak self] in
            let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
                guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
                return CGImageSourceCreateImageAtIndex(source, 0, options)
            }.value
            guard let self, self.itemId == id, self.decoding == sheet else { return }
            self.decoding = nil
            if let image {
                self.decoded = (sheet, image)
                self.arrived += 1
            } else {
                self.sheets[sheet] = nil
            }
        }
    }
}
