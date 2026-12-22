import Foundation

// Watching together (server feature `syncplay`): a room plays one film or episode for
// everyone in it. Play, pause and seek of any member reach every other player, and the
// server repeats the room's state every 10 seconds, so players that drifted apart are
// brought back together.

struct RoomRequest: Encodable {
    var itemId: String
    var position: Double
}

struct RoomCreated: Decodable {
    var code: String
}

/// A room, its members and where it is.
struct Room: Decodable, Equatable {
    struct Member: Decodable, Equatable {
        var username: String?
    }

    var code: String
    var itemId: String
    var title: String?
    var members: [Member]?
    var playing: Bool?
    var position: Double?

    var names: [String] { (members ?? []).map { PlainText.line($0.username, Together.nameLength) } }
}

enum RoomAction: String { case play, pause, seek }

/// Why the room cannot be entered. There is no use in trying again.
enum RoomRefusal: Equatable {
    case notFound, full, signedOut

    var textKey: String {
        switch self {
        case .notFound: return "together_not_found"
        case .full: return "together_full"
        case .signedOut: return "together_sign_in"
        }
    }
}

enum RoomEvent: Equatable {
    /// In the room (also after a lost connection).
    case joined([String], playing: Bool, position: Double)
    case members([String])
    /// Another member did this.
    case did(RoomAction, position: Double, by: String)
    case state(playing: Bool, position: Double)
    /// The connection is gone and is tried again.
    case lost
    case refused(RoomRefusal)
}

enum Together {
    static let feature = "syncplay"
    static let nameLength = 40

    /// Letters and digits of a room code: without `I`, `O`, `0` and `1`.
    private static let alphabet = Set("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
    private static let path = "/together/"

    /// A code as people type it (case, spaces and dashes do not matter), or the whole link to a room.
    static func normalize(_ typed: String) -> String? {
        var text = Substring(typed)
        if let link = typed.range(of: path, options: .backwards) {
            text = typed[link.upperBound...].prefix { !"/?#".contains($0) }
        }
        let code = String(text.filter { !$0.isWhitespace && $0 != "-" }.map { $0.isASCII ? Character($0.uppercased()) : $0 })
        return code.count == 6 && code.allSatisfy(alphabet.contains) ? code : nil
    }

    /// The link's path; the web page opens its player in this room.
    static func link(_ code: String) -> String { path + code }

    /// How far (seconds) a player may drift before it is corrected; less when somebody has just
    /// done something.
    static func outOfStep(_ here: Double, _ there: Double, commanded: Bool) -> Bool {
        abs(here - there) > (commanded ? 0.75 : 2.5)
    }

    static func login(token: String, code: String) -> String { frame(["token": token, "code": code]) }

    /// What the user of this player did, at `position` seconds.
    static func did(_ action: RoomAction, _ position: Double) -> String {
        frame(["type": action.rawValue, "position": max(position, 0)])
    }

    private static func frame(_ fields: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: fields, options: .sortedKeys)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// Any frame of the server, before its parts are checked.
    private struct Frame: Decodable {
        var type: String
        var members: [Room.Member]?
        var action: String?
        var playing: Bool?
        var position: Double?
        var by: String?
        var code: String?
    }

    /// Nil for what this version does not know, or a position that is none.
    static func read(_ text: String) -> RoomEvent? {
        guard let frame = try? ApiClient.decoder.decode(Frame.self, from: Data(text.utf8)) else { return nil }
        let position = frame.position.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let names = (frame.members ?? []).map { PlainText.line($0.username, nameLength) }
        switch frame.type {
        case "joined":
            guard let position, let playing = frame.playing else { return nil }
            return .joined(names, playing: playing, position: position)
        case "members":
            return .members(names)
        case "command":
            guard let position, let action = frame.action.flatMap(RoomAction.init) else { return nil }
            return .did(action, position: position, by: PlainText.line(frame.by, nameLength))
        case "state":
            guard let position, let playing = frame.playing else { return nil }
            return .state(playing: playing, position: position)
        case "error":
            switch frame.code {
            case "room_full": return .refused(.full)
            case "unauthorized": return .refused(.signedOut)
            default: return .refused(.notFound)
            }
        default:
            return nil
        }
    }
}

extension ApiClient {
    /// `POST /api/syncplay/rooms`: opens a room to watch an item together; gives its code.
    func openRoom(_ itemId: String, at position: Double) async throws -> String {
        let room: RoomCreated = try decode(
            try await send("POST", "api/syncplay/rooms", body: encode(RoomRequest(itemId: itemId, position: max(position, 0))))
        )
        return room.code
    }

    /// What a room plays; 404 when it is gone.
    func room(_ code: String) async throws -> Room { try await get("api/syncplay/rooms/\(seg(code))") }
}

/// One member's connection to a room.
@MainActor
final class RoomSocket {
    private let code: String
    private let session: () -> (base: URL, token: String)?
    /// Any signed-in call: renews a token that has expired; the socket cannot.
    private let checkSession: () async throws -> Void
    private let connect: (URL, String) -> TextConnection
    var wait: (Double) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }

    /// Set while this member is in the room.
    private var joined: TextConnection?
    private var sending: Task<Void, Never>?

    private static let delays: [Double] = [1, 2, 4, 8, 15]
    /// The first answer comes within this time.
    private static let helloSeconds = 15.0
    /// The state comes every 10 seconds.
    private static let silenceSeconds = 45.0

    init(
        code: String,
        session: @escaping () -> (base: URL, token: String)?,
        checkSession: @escaping () async throws -> Void,
        connect: @escaping (URL, String) -> TextConnection
    ) {
        self.code = code
        self.session = session
        self.checkSession = checkSession
        self.connect = connect
    }

    /// Tells the room; without a connection there is nobody to tell, and the room's state
    /// counts later.
    func did(_ action: RoomAction, _ position: Double) {
        guard position.isFinite, let joined else { return }
        let before = sending
        // One after another, in the order they were done.
        sending = Task {
            await before?.value
            await joined.send(Together.did(action, position))
        }
    }

    /// Everything said so far is on its way.
    func said() async { await sending?.value }

    /// Stays in the room until cancelled or until the room refuses this member.
    func stay(_ hear: (RoomEvent) -> Void) async {
        var tries = 0
        var renewed = false
        while !Task.isCancelled {
            var refusal: RoomRefusal?
            do {
                try await checkSession()
                refusal = await connection {
                    if case .joined = $0 { tries = 0 }
                    hear($0)
                }
            } catch let e as ApiError where e.isUnauthorized {
                return hear(.refused(.signedOut))
            } catch {}
            if Task.isCancelled { return }
            // The token may have been renewed by another call just before the first frame.
            if refusal == .signedOut, !renewed {
                renewed = true
                continue
            }
            if let refusal { return hear(.refused(refusal)) }
            renewed = false
            hear(.lost)
            await wait(Self.delays[min(tries, Self.delays.count - 1)])
            tries += 1
        }
    }

    /// Nil: the connection was lost.
    private func connection(_ hear: (RoomEvent) -> Void) async -> RoomRefusal? {
        guard let (base, token) = session(), let url = ApiClient.join(base, "api/syncplay/socket") else { return .signedOut }
        let socket = connect(url, Together.login(token: token, code: code))
        defer {
            joined = nil
            socket.close()
        }
        var patience = Self.helloSeconds
        while let text = await socket.next(patience), !Task.isCancelled {
            guard let event = Together.read(text) else { continue }
            if case .refused(let why) = event { return why }
            if case .joined = event {
                patience = Self.silenceSeconds
                joined = socket
            }
            hear(event)
        }
        return nil
    }
}
