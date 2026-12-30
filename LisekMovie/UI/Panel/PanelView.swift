import SwiftUI
import WebKit

/// The administrator's panel: the server's own web panel, signed in with a ticket
/// (`Data/Panel.swift`), so every page of it is here and nobody types the password again.
struct PanelView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var panel: PanelModel
    private let server: String

    init(api: ApiClient, session: Session) {
        _panel = StateObject(wrappedValue: PanelModel(api: api, base: session.baseURL))
        server = session.server.name
    }

    var body: some View {
        VStack(spacing: 0) {
            bar
            ZStack {
                PanelWebView(view: panel.view)
                if let problem = panel.problem {
                    VStack(spacing: 16) {
                        Text(problem).multilineTextAlignment(.center).foregroundColor(Theme.textPrimary)
                        Button(L.t("retry")) { panel.again() }.buttonStyle(SoftButtonStyle())
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black)
                } else if panel.loading {
                    ProgressView().tint(Theme.gold)
                }
            }
        }
        .background(Color.black.ignoresSafeArea())
        .task { await panel.open() }
        .alert(panel.notice ?? "", isPresented: Binding(get: { panel.notice != nil }, set: { if !$0 { panel.notice = nil } })) {
            Button(L.t("close"), role: .cancel) {}
        }
    }

    private var bar: some View {
        HStack(spacing: 4) {
            button("xmark", "panel_close") {
                // Not when the screen disappears: the camera of a file dialog covers it, too.
                panel.close()
                dismiss()
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(L.t("panel_title")).font(.headline).foregroundColor(Theme.textPrimary)
                Text(server).font(.caption).foregroundColor(Theme.textMuted)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            button("arrow.clockwise", "panel_reload") { panel.again() }
            button("safari", "panel_in_browser") { panel.openInBrowser() }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private func button(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundColor(Theme.textPrimary)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(L.t(label))
    }
}

private struct PanelWebView: UIViewRepresentable {
    let view: WKWebView
    func makeUIView(context: Context) -> WKWebView { view }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

/// The page and its session. Only pages of this server open in it; its cookies live in memory
/// and its session ends when it closes.
@MainActor
final class PanelModel: NSObject, ObservableObject {
    @Published private(set) var loading = true
    /// Shown instead of the page.
    @Published private(set) var problem: String?
    /// Shown over the page.
    @Published var notice: String?

    let view: WKWebView
    private let api: ApiClient
    private let site: PanelSite
    private var opened = false

    init(api: ApiClient, base: URL) {
        self.api = api
        site = PanelSite(base: base)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        view = WKWebView(frame: .zero, configuration: config)
        super.init()
        view.navigationDelegate = self
        view.uiDelegate = self
        view.isOpaque = false
        view.backgroundColor = .black
        view.allowsBackForwardNavigationGestures = true
    }

    /// Loads the panel; once, however often the screen appears.
    func open() async {
        guard !opened else { return }
        opened = true
        await load()
    }

    /// "Reload" and "Try again".
    func again() {
        if problem == nil {
            view.reload()
        } else {
            Task { await load() }
        }
    }

    private func load() async {
        loading = true
        problem = nil
        do {
            view.load(URLRequest(url: try await api.panelPage(inApp: true)))
        } catch let error as ApiError where error.status == 404 {
            // A server without tickets: its page asks to sign in.
            view.load(URLRequest(url: site.signInPage))
        } catch let error as ApiError {
            fail(error.status == 403 ? L.t("panel_not_admin") : error.userMessage)
        } catch {
            fail(L.t("error_generic"))
        }
    }

    private func fail(_ text: String) {
        loading = false
        problem = text
    }

    /// The same panel in Safari, signed in there as well.
    func openInBrowser() {
        Task {
            let page = (try? await api.panelPage(inApp: false)) ?? site.signInPage
            _ = await UIApplication.shared.open(page)
        }
    }

    /// Ends the panel's session on the server.
    func close() {
        view.stopLoading()
        let api = self.api
        let base = site.base
        view.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
            guard let token = cookies.first(where: { $0.name == PanelSite.sessionCookie })?.value, !token.isEmpty else { return }
            Task { await api.endPanelSession(base, token: token) }
        }
    }

    /// The screen on top, for the page's questions.
    private var top: UIViewController? {
        var screen = view.window?.rootViewController
        while let next = screen?.presentedViewController { screen = next }
        return screen
    }
}

extension PanelModel: WKNavigationDelegate {
    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.shouldPerformDownload {
            // The panel makes its files in the page, where only a browser can save them.
            notice = L.t("panel_download")
            return decisionHandler(.cancel)
        }
        // Frames inside the panel's own pages (book previews).
        guard action.targetFrame?.isMainFrame != false, let url = action.request.url else { return decisionHandler(.allow) }
        if site.owns(url) || url.absoluteString == "about:blank" { return decisionHandler(.allow) }
        if url.scheme == "https" || url.scheme == "http" { UIApplication.shared.open(url) }
        decisionHandler(.cancel)
    }

    func webView(_ view: WKWebView, decidePolicyFor answer: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if answer.isForMainFrame, let status = (answer.response as? HTTPURLResponse)?.statusCode, status >= 400 {
            // 404: the address of the API alone, without the web panel in front of it.
            fail(L.t(status == 404 ? "panel_missing" : "error_generic"))
            return decisionHandler(.cancel)
        }
        decisionHandler(.allow)
    }

    func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) { loading = false }

    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        // Not for pages refused above.
        guard (error as? URLError)?.code != .cancelled, (error as NSError).domain != "WebKitErrorDomain", problem == nil else { return }
        fail(ApiError.unreachable(error).userMessage)
    }

    /// The system took the page's memory: load it again.
    func webViewWebContentProcessDidTerminate(_ view: WKWebView) { view.reload() }
}

extension PanelModel: WKUIDelegate {
    /// A link to a new window: this server's pages stay here, others go to the browser.
    func webView(_ view: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let url = action.request.url else { return nil }
        if site.owns(url) {
            view.load(action.request)
        } else if url.scheme == "https" || url.scheme == "http" {
            UIApplication.shared.open(url)
        }
        return nil
    }

    func webView(_ view: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        guard let top else { return completionHandler() }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        top.present(alert, animated: true)
    }

    func webView(_ view: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        guard let top else { return completionHandler(false) }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L.t("cancel"), style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        top.present(alert, animated: true)
    }
}
