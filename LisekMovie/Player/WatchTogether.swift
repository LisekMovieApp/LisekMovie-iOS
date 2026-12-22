import UIKit

/// The player's seat in a room: it is there while the video can be seen, the `follower`
/// moves the player, and the controls show the room and who did what.
@MainActor
final class WatchTogether: ObservableObject {
    let code: String
    /// The address others open; nil only for a broken server address.
    let link: URL?
    private(set) var follower: RoomFollower!
    private unowned let playback: PlaybackController
    private let socket: RoomSocket
    private var staying: Task<Void, Never>?
    private var notes: [NSObjectProtocol] = []
    private var refusal: RoomRefusal?
    /// Nil: not connected.
    @Published private(set) var members: [String]?

    init(_ code: String, _ api: ApiClient, _ playback: PlaybackController) {
        self.code = code
        self.playback = playback
        link = api.absolute(Together.link(code))
        let socket = RoomSocket(
            code: code,
            session: { api.session.map { ($0.baseURL, $0.token) } },
            checkSession: { _ = try await api.me() },
            connect: { api.socket($0, hello: $1) }
        )
        self.socket = socket
        follower = RoomFollower(playback, clock: { ProcessInfo.processInfo.systemUptime }) { socket.did($0, $1) }
        // The system pauses a video nobody sees: that is for this phone, not for the room.
        notes.append(NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if VideoViewController.floating == nil { self?.away() }
            }
        })
        notes.append(NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.enter() }
        })
        show()
        enter()
    }

    private func enter() {
        guard staying == nil, refusal == nil else { return }
        staying = Task { [weak self, socket] in
            await socket.stay { self?.hear($0) }
        }
    }

    private func away() {
        staying?.cancel()
        staying = nil
        follower.away()
        members = nil
        show()
    }

    /// The player closed.
    func leave() {
        staying?.cancel()
        staying = nil
        follower.away()
        for note in notes { NotificationCenter.default.removeObserver(note) }
        notes = []
    }

    private func hear(_ event: RoomEvent) {
        guard staying != nil else { return }
        switch event {
        case .joined(let names, let playing, let position):
            members = names
            follower.be(playing: playing, position: position, commanded: true)
        case .members(let names):
            members = names
        case .state(let playing, let position):
            follower.be(playing: playing, position: position, commanded: false)
        case .did(let action, let position, let by):
            follower.did(action, position)
            let key = action == .play ? "together_played" : action == .pause ? "together_paused" : "together_moved"
            playback.showNotice(L.f(key, by))
        case .lost:
            members = nil
        case .refused(let why):
            members = nil
            refusal = why
            follower.alone()
        }
        show()
    }

    private func show() {
        if let refusal {
            playback.subtitle = L.t(refusal.textKey)
        } else if let members {
            playback.subtitle = ([L.f("together_room", code)] + (members.isEmpty ? [] : [members.joined(separator: ", ")])).joined(separator: " · ")
        } else {
            playback.subtitle = L.t("together_connecting")
        }
    }
}

extension PlayerPresenter {
    /// Watches `itemId` in the room `code`. Always in the app's own player: the system's does
    /// not tell when the viewer moves the video.
    static func watch(_ app: AppModel, itemId: String, at position: Double, room code: String) {
        let playback = PlaybackController(api: app.api)
        guard present(app, playback, own: true) else { return }
        playback.join(code)
        playback.start(itemId: itemId, startOver: false, at: position)
    }
}
