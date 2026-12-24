import SwiftUI
import UIKit

/// Remote control from the administrator's panel: carries the commands out and shows the
/// administrator's messages over everything. Connected only while the app is on the
/// screen, so it costs no battery in the background.
@MainActor
final class RemoteControl {
    private weak var app: AppModel?
    private var listening: Task<Void, Never>?
    private var connectedTo: String?
    private var visible = false

    /// The message on the screen, and whether the video was paused for it.
    private var shown: RemoteNotice?
    private var resumeAfter = false
    private var window: UIWindow?
    private var timer: Task<Void, Never>?

    init(_ app: AppModel) { self.app = app }

    /// The session changed, or the app came to the front or left it.
    func update(serverId: String?, visible: Bool) {
        self.visible = visible
        let wanted = visible ? serverId : nil
        guard wanted != connectedTo else { return }
        connectedTo = wanted
        listening?.cancel()
        guard wanted != nil, let api = app?.api else { return }
        let socket = RemoteSocket(
            session: { api.session.map { ($0.baseURL, $0.token) } },
            hello: { try await api.hello($0) },
            checkSession: { _ = try await api.me() },
            connect: { api.socket($0, hello: $1) }
        )
        listening = Task.detached { [weak self] in
            await socket.listen { command in await self?.carryOut(command) ?? .failed }
        }
    }

    private func carryOut(_ command: RemoteCommand) -> RemoteOutcome {
        let playing = NowPlaying.shared.current
        switch command {
        case .pause, .resume, .seek:
            guard let playing, playing.canControl else { return .nothingPlaying }
            switch command {
            case .pause:
                playing.pause()
                return .paused
            case .resume:
                playing.resume()
                return .playing
            case .seek(let seconds):
                // Live TV has nowhere to go.
                guard playing.canSeek else { return .failed }
                let wasPlaying = playing.isPlaying
                playing.skip(Double(seconds))
                return wasPlaying ? .playing : .paused
            default: return .failed
            }
        case .stop(let note):
            guard let playing else { return .nothingPlaying }
            // The place is saved and the session on the server ends as it closes.
            playing.stop()
            if let note { show(note) }
            return .stopped
        case .gotoHome(let note):
            guard let app else { return .failed }
            NowPlaying.shared.audio?.pause()
            NowPlaying.shared.video?.stop()
            closeScreens()
            app.goHome()
            if let note { show(note) }
            return .home
        case .message(let notice):
            show(notice)
            return .shown
        case .reload:
            guard let app else { return .failed }
            app.reload()
            return .reloading
        }
    }

    /// Sheets and players over the main screen.
    private func closeScreens() {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
        window?.rootViewController?.dismiss(animated: true)
    }

    // MARK: Messages

    private func show(_ notice: RemoteNotice) {
        // A message in place of another: the video still waits for the last.
        if notice.pauseVideo, let video = NowPlaying.shared.video, video.canControl, video.isPlaying {
            video.pause()
            resumeAfter = true
        }
        shown = notice
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard let scene else { return }
        let window = self.window ?? UIWindow(windowScene: scene)
        let screen = UIHostingController(rootView: RemoteNoticeView(notice: notice) { [weak self] in self?.closeNotice() })
        screen.view.backgroundColor = .clear
        window.rootViewController = screen
        // Over the player and every sheet; not the key window, so the keyboard stays.
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = .dark
        window.isHidden = false
        self.window = window
        UIAccessibility.post(notification: .screenChanged, argument: nil)

        timer?.cancel()
        guard notice.seconds > 0 else { return }
        timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(notice.seconds) * 1_000_000_000)
            if !Task.isCancelled { self?.closeNotice() }
        }
    }

    private func closeNotice() {
        guard shown != nil else { return }
        shown = nil
        timer?.cancel()
        window?.isHidden = true
        window = nil
        // Not in the background: a video paused by leaving the app stays paused.
        if resumeAfter, visible { NowPlaying.shared.video?.resume() }
        resumeAfter = false
    }
}

/// The administrator's message. Plain text: nothing in it is a link or formatting.
struct RemoteNoticeView: View {
    let notice: RemoteNotice
    let close: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.8).ignoresSafeArea()
            VStack(spacing: 20) {
                Text(verbatim: notice.title.isEmpty ? L.t(notice.warning ? "remote_warning" : "remote_message") : notice.title)
                    .font(.title3.weight(.semibold))
                    .foregroundColor(notice.warning ? Theme.warning : Theme.gold)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                ViewThatFits(in: .vertical) {
                    message
                    ScrollView { message }
                }
                Button(L.t("remote_ok"), action: close).buttonStyle(GoldButtonStyle())
            }
            .padding(24)
            .frame(maxWidth: 480)
            .background(Theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border))
            .padding(24)
        }
        .accessibilityAddTraits(.isModal)
    }

    private var message: some View {
        Text(verbatim: notice.text)
            .foregroundColor(Theme.textPrimary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }
}
