import PDFKit
import SwiftUI
import WebKit

/// Shows one page of a book. The book comes from somebody else: no scripts run, and nothing
/// is loaded from outside of it.
struct BookWebView: UIViewRepresentable {
    struct Source {
        var path: String
        var read: (String) -> Data?
    }

    static let scheme = "lisekmovie-book"
    /// Only what is in the book itself.
    static let policy = "default-src 'none'; img-src \(scheme): data:; style-src \(scheme): 'unsafe-inline'; font-src \(scheme): data:; media-src \(scheme):"

    let source: Source
    let css: String
    let start: Double
    let anchor: String?
    let moved: (Double) -> Void
    /// A link to another place of the book.
    let follow: (String, String?) -> Void

    static func address(_ path: String, _ anchor: String? = nil) -> URL? {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = "book"
        parts.path = "/" + path
        parts.fragment = anchor
        return parts.url
    }

    /// The page with the reader's look in it.
    static func styled(_ html: Data, _ css: String) -> Data {
        let style = Data("<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"/><style>\(css)</style>".utf8)
        for (mark, before) in [("</head>", true), ("</HEAD>", true), ("<body", true)] {
            if let place = html.range(of: Data(mark.utf8)) {
                var out = html
                out.insert(contentsOf: style, at: before ? place.lowerBound : place.upperBound)
                return out
            }
        }
        return style + html
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(context.coordinator, forURLScheme: Self.scheme)
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.dataDetectorTypes = []
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.scrollView.delegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .clear
        view.allowsLinkPreview = false
        context.coordinator.open(view, at: start, anchor: anchor)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        let old = context.coordinator.page
        context.coordinator.page = self
        if old.css != css {
            // Another look: the same place in the new layout.
            context.coordinator.open(view, at: context.coordinator.place(view.scrollView), anchor: nil)
        } else if old.start != start || old.anchor != anchor {
            context.coordinator.open(view, at: start, anchor: anchor)
        }
    }

    final class Coordinator: NSObject, WKURLSchemeHandler, WKNavigationDelegate, UIScrollViewDelegate {
        var page: BookWebView
        private var wanted: Double?

        init(_ page: BookWebView) { self.page = page }

        func open(_ view: WKWebView, at place: Double, anchor: String?) {
            wanted = anchor == nil ? place : nil
            if let url = BookWebView.address(page.source.path, anchor) {
                view.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
            }
        }

        func webView(_ view: WKWebView, start task: WKURLSchemeTask) {
            guard let url = task.request.url else { return task.didFailWithError(URLError(.badURL)) }
            let path = String(url.path.drop { $0 == "/" })
            guard let data = page.source.read(path) else { return task.didFailWithError(URLError(.fileDoesNotExist)) }
            let type = EpubBook.mime(path)
            let body = type.contains("html") ? BookWebView.styled(data, page.css) : data
            let headers = ["Content-Type": type.contains("html") ? type + "; charset=utf-8" : type, "Content-Security-Policy": BookWebView.policy]
            guard let answer = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers) else { return }
            task.didReceive(answer)
            task.didReceive(body)
            task.didFinish()
        }

        func webView(_ view: WKWebView, stop task: WKURLSchemeTask) {}

        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url, action.navigationType == .linkActivated else {
                // Only the book's own pages; nothing else opens by itself.
                return decisionHandler(action.request.url?.scheme == BookWebView.scheme ? .allow : .cancel)
            }
            if url.scheme == BookWebView.scheme {
                let path = String(url.path.drop { $0 == "/" })
                if path == page.source.path { return decisionHandler(.allow) }
                page.follow(path, url.fragment)
            } else if url.scheme == "https" || url.scheme == "http" {
                UIApplication.shared.open(url)
            }
            decisionHandler(.cancel)
        }

        func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
            guard let place = wanted else { return }
            restore(view, place, tries: 10)
        }

        /// The page is as long as it will be only a moment after it loaded.
        private func restore(_ view: WKWebView, _ place: Double, tries: Int, last: CGFloat = -1) {
            let scroll = view.scrollView
            let length = scroll.contentSize.height - scroll.bounds.height
            if tries > 0, length != last || length <= 0 && place > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self, weak view] in
                    if let view { self?.restore(view, place, tries: tries - 1, last: length) }
                }
                return
            }
            scroll.setContentOffset(CGPoint(x: 0, y: max(length * place, 0)), animated: false)
            wanted = nil
        }

        func place(_ scroll: UIScrollView) -> Double {
            let length = scroll.contentSize.height - scroll.bounds.height
            return length > 1 ? min(max(scroll.contentOffset.y / length, 0), 1) : 0
        }

        func scrollViewDidScroll(_ scroll: UIScrollView) {
            // Not while the page is being laid out.
            guard wanted == nil, scroll.isDragging || scroll.isDecelerating || scroll.isTracking else { return }
            page.moved(place(scroll))
        }

        func scrollViewDidScrollToTop(_ scroll: UIScrollView) { page.moved(0) }
        func viewForZooming(in scroll: UIScrollView) -> UIView? { nil }
    }
}

struct PdfPages: UIViewRepresentable {
    let document: PDFDocument
    let page: Int
    let turned: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(turned) }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = document
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = .black
        if let first = document.page(at: page) { DispatchQueue.main.async { view.go(to: first) } }
        context.coordinator.watch(view)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.turned = turned
        guard let now = view.currentPage, document.index(for: now) != page, context.coordinator.last != page,
              let wanted = document.page(at: page) else { return }
        view.go(to: wanted)
    }

    final class Coordinator: NSObject {
        var turned: (Int) -> Void
        var last = -1
        private var observer: NSObjectProtocol?

        init(_ turned: @escaping (Int) -> Void) { self.turned = turned }

        func watch(_ view: PDFView) {
            observer = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak self, weak view] _ in
                guard let self, let view, let page = view.currentPage, let n = view.document?.index(for: page), n != self.last else { return }
                self.last = n
                self.turned(n)
            }
        }

        deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    }
}

/// Pages of a comic, turned sideways; manga from right to left.
struct ComicPages: View {
    @EnvironmentObject private var app: AppModel
    let file: EbookFile
    let pages: Int
    let rightToLeft: Bool
    @ObservedObject var reader: BookReader

    var body: some View {
        TabView(selection: Binding(get: { reader.section }, set: { reader.go(to: $0) })) {
            ForEach(0..<pages, id: \.self) { n in
                // Only the pages around the open one are loaded.
                Group {
                    if abs(n - reader.section) <= 1 { ComicPage(path: file.pagePath(n)) } else { Color.black }
                }
                .tag(n)
                .accessibilityLabel(L.f("ebooks_page", n + 1, pages))
                .environment(\.layoutDirection, .leftToRight)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
        .background(Color.black)
    }
}

/// One page, enlarged with two fingers or a double tap.
private struct ComicPage: View {
    @EnvironmentObject private var app: AppModel
    let path: String
    @State private var picture: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            Color.black
            if let picture {
                ZoomablePicture(picture: picture)
            } else if failed {
                StateView(kind: .failed) { Task { await load() } }
            } else {
                ProgressView()
            }
        }
        .task { if picture == nil { await load() } }
    }

    private func load() async {
        failed = false
        guard let url = app.api.absolute(path) else { return }
        // Sharp enough to enlarge.
        let target = ArtworkTarget(size: CGSize(width: 2048, height: 3072), scale: 1, fill: false)
        picture = await app.api.artwork(url, target: target)
        failed = picture == nil && !Task.isCancelled
    }
}

struct ZoomablePicture: UIViewRepresentable {
    let picture: UIImage

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.maximumZoomScale = 4
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.delegate = context.coordinator
        let image = UIImageView(image: picture)
        image.contentMode = .scaleAspectFit
        image.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        image.frame = scroll.bounds
        scroll.addSubview(image)
        context.coordinator.image = image
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap))
        tap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(tap)
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) { context.coordinator.image?.image = picture }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var image: UIImageView?
        func viewForZooming(in scroll: UIScrollView) -> UIView? { image }

        @objc func doubleTap(_ tap: UITapGestureRecognizer) {
            guard let scroll = tap.view as? UIScrollView else { return }
            guard scroll.zoomScale == 1 else { return scroll.setZoomScale(1, animated: true) }
            let at = tap.location(in: image)
            let size = CGSize(width: scroll.bounds.width / 2.5, height: scroll.bounds.height / 2.5)
            scroll.zoom(to: CGRect(x: at.x - size.width / 2, y: at.y - size.height / 2, width: size.width, height: size.height), animated: true)
        }
    }
}
