import SwiftUI
import UIKit
import ImageIO

/// Round up in physical pixels so small layout changes reuse a thumbnail.
struct ArtworkTarget: Hashable {
    let width: Int
    let height: Int
    let fill: Bool

    init(size: CGSize, scale: CGFloat, fill: Bool) {
        func pixels(_ points: CGFloat) -> Int {
            guard points.isFinite, points > 0 else { return 0 }
            return Int(ceil(min(4096, points * scale) / 32)) * 32
        }
        width = pixels(size.width)
        height = pixels(size.height)
        self.fill = fill
    }

    /// ImageIO takes the longer edge. Fill must cover both axes, including
    /// a wide backdrop displayed in a tall phone banner.
    func longestEdge(sourceWidth: Int, sourceHeight: Int) -> Int {
        let x = Double(width) / Double(sourceWidth)
        let y = Double(height) / Double(sourceHeight)
        let factor = min(1, fill ? max(x, y) : min(x, y))
        return Int(min(4096, ceil(Double(max(sourceWidth, sourceHeight)) * factor)))
    }
}

/// One cache per signed-in session. Downloads for different target sizes
/// share the same bytes. Only the small decoded images survive in NSCache.
actor ImageCache {
    private let memory = NSCache<NSString, UIImage>()
    private struct Download {
        let task: Task<Data?, Never>
        var readers: Set<UUID>
    }
    private var running: [URL: Download] = [:]
    private var memoryGeneration = 0

    func trimMemory() {
        memoryGeneration &+= 1
        memory.removeAllObjects()
    }

    private func release(_ reader: UUID, for url: URL) {
        guard running[url]?.readers.remove(reader) != nil else { return }
        if running[url]?.readers.isEmpty == true {
            running.removeValue(forKey: url)?.task.cancel()
        }
    }

    init() {
        memory.countLimit = 300
        memory.totalCostLimit = ProcessInfo.processInfo.physicalMemory <= 4_294_967_296
            ? 48 * 1024 * 1024 : 96 * 1024 * 1024
    }

    func image(_ url: URL, target: ArtworkTarget, load: @escaping @Sendable (URL) async -> Data?) async -> UIImage? {
        guard target.width > 0, target.height > 0, !Task.isCancelled else { return nil }
        let key = "\(target.width)x\(target.height)-\(target.fill)-\(url.absoluteString)" as NSString
        if let hit = memory.object(forKey: key) { return hit }
        let generation = memoryGeneration
        let reader = UUID()
        let task: Task<Data?, Never>
        if let current = running[url] {
            task = current.task
            running[url]?.readers.insert(reader)
        } else {
            task = Task<Data?, Never> { await load(url) }
            running[url] = Download(task: task, readers: [reader])
        }
        // Scrolling one cell away must not stop another cell using the same URL.
        let bytes = await withTaskCancellationHandler(operation: {
            await task.value
        }, onCancel: {
            Task { await self.release(reader, for: url) }
        })
        release(reader, for: url)
        guard !Task.isCancelled, let bytes else { return nil }
        // Another waiter may already have decoded the same size during await.
        if let hit = memory.object(forKey: key) { return hit }
        guard let cg = Self.thumbnail(bytes, target: target) else { return nil }
        let result = UIImage(cgImage: cg)
        if generation == memoryGeneration && !Task.isCancelled {
            memory.setObject(result, forKey: key, cost: cg.bytesPerRow * cg.height)
        }
        return result
    }

    private static func thumbnail(_ data: Data, target: ArtworkTarget) -> CGImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { return nil }
        let rotated = (5...8).contains(props[kCGImagePropertyOrientation] as? Int ?? 1)
        let maxEdge = target.longestEdge(sourceWidth: rotated ? h : w, sourceHeight: rotated ? w : h)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxEdge,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

extension ApiClient {
    @MainActor
    func artwork(_ url: URL, target: ArtworkTarget) async -> UIImage? {
        let cache = artworkCache
        var smaller: URL?
        if let base = session?.baseURL {
            smaller = await hello()?.variant(of: url, base: base, width: target.width, height: target.height)
        }
        var image = await cache.image(smaller ?? url, target: target) { await self.picture($0) }
        // The original when the server could not scale it.
        if image == nil, smaller != nil, !Task.isCancelled {
            image = await cache.image(url, target: target) { await self.picture($0) }
        }
        return cache === artworkCache && !Task.isCancelled ? image : nil
    }
}

private struct ArtworkKey: Hashable {
    let url: URL?
    let target: ArtworkTarget
    let cache: ObjectIdentifier
}

struct RemoteImage: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.displayScale) private var scale
    let path: String?
    var contentMode: ContentMode = .fill
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { geo in
            let target = ArtworkTarget(size: geo.size, scale: scale, fill: contentMode == .fill)
            let key = ArtworkKey(url: app.api.absolute(path), target: target, cache: ObjectIdentifier(app.api.artworkCache))
            ZStack {
                Theme.surface
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .transition(.opacity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .task(id: key) {
                image = nil
                guard let url = key.url else { return }
                let loaded = await app.api.artwork(url, target: target)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.15)) { image = loaded }
            }
        }
    }
}
