import AVFoundation
import AVKit
import SwiftUI

/// The picture of a player.
final class PlayerPicture: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

/// The full-screen player: the picture under `PlayerControls`. With picture in picture the
/// video goes on in a small window while this screen is closed.
final class VideoViewController: UIViewController {
    /// The player whose video is in the small window. Nothing else holds it meanwhile.
    private(set) static var floating: VideoViewController?

    private let controller: VideoPlayback
    private let previews: TrickplayImages
    private let picture = PlayerPicture()
    private var pip: AVPictureInPictureController?
    private var active: NSObjectProtocol?

    init(_ controller: VideoPlayback, previews: TrickplayImages) {
        self.controller = controller
        self.previews = previews
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        picture.playerLayer.player = controller.player
        picture.playerLayer.videoGravity = .resizeAspect
        if AVPictureInPictureController.isPictureInPictureSupported() {
            pip = AVPictureInPictureController(playerLayer: picture.playerLayer)
            pip?.delegate = self
            // Leaving the app while the video plays.
            pip?.canStartPictureInPictureAutomaticallyFromInline = true
            // Its own jump buttons would go past the room.
            pip?.requiresLinearPlayback = !controller.canSeek || (controller as? PlaybackController)?.room != nil
        }
        let float: (() -> Void)? = pip == nil ? nil : { [weak self] in self?.pip?.startPictureInPicture() }
        let controls = UIHostingController(rootView: PlayerControls(
            controller: controller,
            previews: previews,
            close: { [weak self] in self?.dismiss(animated: true) },
            fill: { [weak self] in self?.picture.playerLayer.videoGravity = $0 ? .resizeAspectFill : .resizeAspect },
            float: float
        ))
        controls.view.backgroundColor = .clear
        addChild(controls)
        for part in [picture, controls.view!] {
            part.frame = view.bounds
            part.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(part)
        }
        controls.didMove(toParent: self)
        // Back in the app with this screen still open: the video returns to it.
        active = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, Self.floating === self, self.presentingViewController != nil else { return }
                self.pip?.stopPictureInPicture()
            }
        }
    }

    deinit { if let active { NotificationCenter.default.removeObserver(active) } }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isBeingDismissed || presentingViewController == nil, Self.floating !== self else { return }
        end()
    }

    /// Ends the playback, wherever its picture is.
    func finish() {
        if presentingViewController != nil {
            if Self.floating === self { Self.floating = nil }
            pip?.stopPictureInPicture()
            dismiss(animated: true)
        } else {
            end()
        }
    }

    private func end() {
        if Self.floating === self { Self.floating = nil }
        pip?.stopPictureInPicture()
        controller.close()
        previews.clear()
    }

    // MARK: Small window

    /// The video is in the small window. Asked for in the app: its screen makes room.
    func floatStarted(inApp: Bool) {
        if let other = Self.floating, other !== self { other.end() }
        Self.floating = self
        if inApp { dismiss(animated: true) }
    }

    /// The viewer wants the whole screen again.
    func returnToScreen(_ done: @escaping (Bool) -> Void) {
        guard !controller.closed else { return done(false) }
        Self.floating = nil
        guard presentingViewController == nil else { return done(true) }
        guard let top = PlayerPresenter.topViewController() else {
            end()
            return done(false)
        }
        top.present(self, animated: true) { done(true) }
    }

    /// The small window is gone. Closed by the viewer with no screen behind it: the end.
    func floatStopped() {
        guard Self.floating === self else { return }
        Self.floating = nil
        if presentingViewController == nil { end() }
    }
}

extension VideoViewController: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        floatStarted(inApp: false)
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        floatStopped()
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        floatStarted(inApp: UIApplication.shared.applicationState == .active)
    }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        returnToScreen(completionHandler)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        floatStopped()
    }
}
