import Foundation

// Remote control from the administrator's panel (server feature `remote_commands`, protocol 1;
// the server's docs/API_KLIENTOW.md, section 9). Commands come only through the notification
// socket of the app's own session: never from links or other apps.

/// A message shown over everything, also over the player. Plain text.
struct RemoteNotice: Equatable {
    var title = ""
    var text: String
    var warning = false
    /// Closes by itself after this time; 0: only by the user.
    var seconds: Int
    /// The video waits until the message is closed.
    var pauseVideo = false
}

enum RemoteCommand: Equatable {
    case pause
    case resume
    case stop(RemoteNotice?)
    /// Seconds forward (negative: back), never 0.
    case seek(Int)
    case gotoHome(RemoteNotice?)
    case message(RemoteNotice)
    case reload
}

/// What the app is doing after a command, or why it was not carried out.
enum RemoteOutcome {
    case paused, playing, stopped, home, shown, reloading
    case nothingPlaying, unsupported, badParameters, failed

    var ok: Bool { error == nil }

    var state: String? {
        switch self {
        case .paused: return "paused"
        case .playing: return "playing"
        case .stopped: return "stopped"
        case .home: return "home"
        case .shown: return "shown"
        case .reloading: return "reloading"
        case .nothingPlaying: return "idle"
        default: return nil
        }
    }

    var error: String? {
        switch self {
        case .nothingPlaying: return "nothing_playing"
        case .unsupported: return "unsupported"
        case .badParameters: return "bad_parameters"
        case .failed: return "failed"
        default: return nil
        }
    }
}

/// A frame from the server.
enum RemoteFrame: Equatable {
    case ready
    case signedOut
    case command(id: String, RemoteCommand)
    /// A command that cannot be carried out, with the reason.
    case refused(id: String, RemoteOutcome)
    /// Something for others: library news, broken text.
    case other
}

enum RemoteProtocol {
    static let feature = "remote_commands"
    /// The commands this app carries out, announced in the first frame.
    static let supported = ["pause", "resume", "stop", "seek", "goto_home", "message", "reload"]

    private static let version = 1
    private static let maxSeek = 3600
    private static let maxMessageSeconds = 300
    private static let messageSeconds = 10
    private static let noteSeconds = 8

    private struct Login: Encodable {
        var token: String
        var remote: [String]
        var app: String
    }

    private struct Ack: Encodable {
        var type = "remote_ack"
        var id: String
        var ok: Bool
        var state: String?
        var error: String?
    }

    static func login(token: String, app: String) -> String {
        json(Login(token: token, remote: supported, app: app))
    }

    static func ack(_ id: String, _ outcome: RemoteOutcome) -> String {
        json(Ack(id: id, ok: outcome.ok, state: outcome.state, error: outcome.error))
    }

    private static func json<T: Encodable>(_ value: T) -> String {
        (try? JSONEncoder().encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    static func read(_ text: String) -> RemoteFrame {
        guard let frame = try? JSONDecoder().decode(Frame.self, from: Data(text.utf8)) else { return .other }
        switch frame.type {
        case "ready"?: return .ready
        case "signed_out"?: return .signedOut
        case "remote_command"?:
            // Without a proper id there is nothing to answer to.
            guard let id = frame.id, UUID(uuidString: id) != nil else { return .other }
            return command(id, frame)
        default: return .other
        }
    }

    private static func command(_ id: String, _ frame: Frame) -> RemoteFrame {
        guard frame.version == version else { return .refused(id: id, .unsupported) }
        switch frame.command {
        case "pause"?: return .command(id: id, .pause)
        case "resume"?: return .command(id: id, .resume)
        case "stop"?: return .command(id: id, .stop(note(frame)))
        case "goto_home"?: return .command(id: id, .gotoHome(note(frame)))
        case "reload"?: return .command(id: id, .reload)
        case "seek"?:
            guard let seconds = frame.seconds, seconds != 0, abs(seconds) <= maxSeek else { return .refused(id: id, .badParameters) }
            return .command(id: id, .seek(seconds))
        case "message"?:
            let text = PlainText.lines(frame.text, 500)
            let seconds = frame.hasDuration ? frame.duration : messageSeconds
            guard !text.isEmpty, let seconds else { return .refused(id: id, .badParameters) }
            return .command(id: id, .message(RemoteNotice(
                title: PlainText.line(frame.title, 80),
                text: text,
                warning: frame.level == "warning",
                seconds: min(max(seconds, 0), maxMessageSeconds),
                pauseVideo: frame.pauseVideo
            )))
        default: return .refused(id: id, .unsupported)
        }
    }

    /// "The administrator stopped playback", sent with another command.
    private static func note(_ frame: Frame) -> RemoteNotice? {
        let text = PlainText.line(frame.note, 120)
        return text.isEmpty ? nil : RemoteNotice(text: text, seconds: noteSeconds)
    }

    /// A frame as sent; a field of the wrong type counts as missing.
    private struct Frame: Decodable {
        var type, id, command, note, title, text, level: String?
        var version, seconds, duration: Int?
        var hasDuration: Bool
        var pauseVideo: Bool

        enum Key: String, CodingKey {
            case type, id, command, note, title, text, level, v, seconds
            case duration = "duration_seconds"
            case pauseVideo = "pause_video"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            func string(_ key: Key) -> String? { try? c.decode(String.self, forKey: key) }
            // The server writes some of them as `20.0`.
            func whole(_ key: Key) -> Int? {
                guard let value = try? c.decode(Double.self, forKey: key), abs(value) < 1e9 else { return nil }
                return Int(value.rounded())
            }
            type = string(.type)
            id = string(.id)
            command = string(.command)
            note = string(.note)
            title = string(.title)
            text = string(.text)
            level = string(.level)
            version = whole(.v)
            seconds = whole(.seconds)
            duration = whole(.duration)
            hasDuration = c.contains(.duration)
            pauseVideo = (try? c.decode(Bool.self, forKey: .pauseVideo)) ?? false
        }
    }
}

/// Ids of the last commands: one that comes again is not carried out twice.
struct SeenCommands {
    var kept = 256
    private var ids: [String] = []

    init(kept: Int = 256) { self.kept = kept }

    /// Whether this id is new.
    mutating func add(_ id: String) -> Bool {
        guard !ids.contains(id) else { return false }
        if ids.count == kept { ids.removeFirst() }
        ids.append(id)
        return true
    }
}

/// The wait before the next try, in seconds: 2, 4, 8… up to 60.
struct Backoff {
    private var tries = 0

    mutating func next() -> Double {
        tries = min(tries + 1, 6)
        return Double(min(1 << tries, 60))
    }

    mutating func reset() { tries = 0 }
}
