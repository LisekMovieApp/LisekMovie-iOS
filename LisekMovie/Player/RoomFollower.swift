import Foundation

/// What `RoomFollower` needs of a player; positions in seconds.
@MainActor
protocol FollowingPlayer: AnyObject {
    /// A stream is open, so a seek reaches it.
    var isOpen: Bool { get }
    var isGoing: Bool { get }
    var place: Double { get }
    /// 0 while unknown.
    var length: Double { get }
    func follow(to seconds: Double)
    func follow(playing: Bool)
}

/// Keeps a player where its room is, and tells the room what the user does. Everything that
/// starts, stops or moves the player and does not come from the room counts as done by the
/// user: buttons, a phone call that takes the sound, the administrator's panel.
@MainActor
final class RoomFollower {
    /// Where the room is; it moves on by itself while playing.
    private struct Place {
        var playing: Bool
        var position: Double
        var at: Double
    }

    private unowned let player: FollowingPlayer
    private let tell: (RoomAction, Double) -> Void
    /// Seconds that only go forward.
    private let clock: () -> Double
    private var room: Place?
    /// The player waits, paused, until it is known where the room is.
    private var held = false
    /// A new stream: it has not been brought to the room's place yet.
    private var fresh = true
    private var correctedAt: Double?

    private static let correctEvery = 20.0

    init(_ player: FollowingPlayer, clock: @escaping () -> Double, tell: @escaping (RoomAction, Double) -> Void) {
        self.player = player
        self.clock = clock
        self.tell = tell
    }

    /// Whether a stream that opens now plays at once.
    func opening() -> Bool {
        fresh = true
        held = room == nil
        return room?.playing == true
    }

    /// The stream is ready (first time, or after buffering).
    func ready() {
        let first = fresh
        fresh = false
        follow(first)
    }

    /// The room is there; `commanded`: somebody has just done something, so small
    /// differences count too.
    func be(playing: Bool, position: Double, commanded: Bool) {
        room = Place(playing: playing, position: position, at: clock())
        held = false
        follow(commanded)
    }

    func did(_ action: RoomAction, _ position: Double) {
        let playing: Bool
        switch action {
        case .play: playing = true
        case .pause: playing = false
        case .seek: playing = room?.playing ?? player.isGoing
        }
        be(playing: playing, position: position, commanded: true)
    }

    /// Out of the room for now (another app is in front): nothing is told or followed.
    func away() { room = nil }

    /// The room refused this member: the player goes on alone.
    func alone() {
        room = nil
        if held { player.follow(playing: true) }
        held = false
    }

    // MARK: What the player did

    func playingChanged(_ playing: Bool) {
        guard let now = room, now.playing != playing else { return }
        room = Place(playing: playing, position: player.place, at: clock())
        tell(playing ? .play : .pause, player.place)
    }

    /// The user moved the player.
    func moved(to seconds: Double) {
        guard let now = room else { return }
        room = Place(playing: now.playing, position: seconds, at: clock())
        tell(.seek, seconds)
    }

    private func follow(_ commanded: Bool) {
        guard let room, !fresh, player.isOpen else { return }
        var target = room.position + (room.playing ? clock() - room.at : 0)
        // The room's clock runs on after the end of the film.
        if player.length > 1 { target = min(target, player.length - 1) }
        // A slow connection would otherwise jump again before it recovers.
        let patient = !commanded && correctedAt.map { clock() - $0 < Self.correctEvery } == true
        if !patient, Together.outOfStep(player.place, target, commanded: commanded) {
            correctedAt = clock()
            player.follow(to: target)
        }
        if player.isGoing != room.playing { player.follow(playing: room.playing) }
    }
}
