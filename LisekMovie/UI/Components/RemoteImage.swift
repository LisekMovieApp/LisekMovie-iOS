import SwiftUI
import UIKit

/// Posters and backdrops need the session header, so AsyncImage cannot load them.
actor ImageCache {
    static let shared = ImageCache()

    private let memory = NSCache<NSURL, UIImage>()
    private var running: [URL: Task<UIImage?, Never>] = [:]

    init() { memory.countLimit = 300 }

    func image(_ url: URL, api: ApiClient) async -> UIImage? {
        if let hit = memory.object(forKey: url as NSURL) { return hit }
        if let task = running[url] { return await task.value }
        let task = Task<UIImage?, Never> {
            guard let data = try? await api.imageData(url) else { return nil }
            return UIImage(data: data)?.preparingForDisplay() ?? UIImage(data: data)
        }
        running[url] = task
        let result = await task.value
        running[url] = nil
        if let result { memory.setObject(result, forKey: url as NSURL) }
        return result
    }
}

/// An image from the server; a dark placeholder while it loads or when it has none.
struct RemoteImage: View {
    @EnvironmentObject private var app: AppModel
    let path: String?
    var contentMode: ContentMode = .fill

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Theme.surface
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            }
        }
        .task(id: path) {
            image = nil
            guard let url = app.api.absolute(path) else { return }
            let loaded = await ImageCache.shared.image(url, api: app.api)
            withAnimation(.easeOut(duration: 0.15)) { image = loaded }
        }
    }
}
