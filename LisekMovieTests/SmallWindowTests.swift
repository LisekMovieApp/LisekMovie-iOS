import XCTest
@testable import LisekMovie

/// The player screen and the small window (picture in picture). The simulator has no such
/// window: the tests tell the screen what the system would.
@MainActor
final class SmallWindowTests: XCTestCase {
    private var window: UIWindow!

    override func setUp() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
    }

    override func tearDown() async throws {
        VideoViewController.floating?.finish()
        window.isHidden = true
    }

    private func open() async throws -> (VideoPlayback, VideoViewController) {
        let playback = VideoPlayback()
        let api = StubServer.client { _ in (404, "") }
        let screen = VideoViewController(playback, previews: TrickplayImages(api: api))
        window.rootViewController?.present(screen, animated: false)
        try await until("shown") { screen.view.window != nil }
        return (playback, screen)
    }

    private func until(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<100 where !done() { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertTrue(done(), what)
    }

    func testClosingTheScreenEndsTheVideo() async throws {
        let (playback, screen) = try await open()
        screen.finish()
        try await until("ended") { playback.closed }
    }

    func testTheVideoGoesOnInTheSmallWindow() async throws {
        let (playback, screen) = try await open()
        screen.floatStarted(inApp: true)
        try await until("the screen made room") { screen.presentingViewController == nil }
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertFalse(playback.closed)
        XCTAssertTrue(VideoViewController.floating === screen)

        var back = false
        screen.returnToScreen { back = $0 }
        try await until("back on the screen") { back }
        screen.floatStopped()
        XCTAssertNil(VideoViewController.floating)
        XCTAssertFalse(playback.closed)

        screen.floatStarted(inApp: true)
        try await until("small again") { screen.presentingViewController == nil }
        screen.floatStopped()
        XCTAssertTrue(playback.closed, "the small window was closed")
        XCTAssertNil(VideoViewController.floating)
    }

    /// Leaving the app keeps the screen, and coming back finds the video on it.
    func testLeavingTheApp() async throws {
        let (playback, screen) = try await open()
        screen.floatStarted(inApp: false)
        XCTAssertNotNil(screen.presentingViewController)
        screen.floatStopped()
        XCTAssertFalse(playback.closed)
        screen.finish()
        try await until("ended") { playback.closed }
    }
}
