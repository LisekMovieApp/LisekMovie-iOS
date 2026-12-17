import Foundation
import OSLog

// Bug reports sent to the server (`POST /api/reports`, feature `bug_reports` in
// `/api/client/hello`). The API is proposed in LisekMovie-Desktop
// proposals/BUG_REPORTS.md; the desktop and Android clients send the same report.

/// The part of `/api/client/hello` this client reads.
struct ClientHello: Decodable {
    var product: String?
    var features: [String]?
}

/// The JSON part `report` of `POST /api/reports` (keys become snake_case).
struct BugReportRequest: Encodable {
    var description: String
    var category: String
    var appVersion: String?
    var platform: String?
    var osVersion: String?
    var device: String?
    var language: String?
    var screen: String?
    var log: String?
}

/// Answer of `POST /api/reports`.
struct BugReportCreated: Decodable {
    var id: String?
    var createdAt: String?
}

enum BugReports {
    static let feature = "bug_reports"
    static let maxDescription = 5000
    static let maxLogBytes = 256 * 1024
    static let maxPictureBytes = 5 * 1024 * 1024
    /// Values of `category`, in the order the form shows them.
    static let categories = ["playback", "ui", "account", "downloads", "other"]

    private static let scheme = try! NSRegularExpression(
        pattern: #"(?i)\b(bearer|basic)\s+[^\s"',;&)}\]]+"#
    )
    private static let keyValue = try! NSRegularExpression(
        pattern: #"(?i)((?<![A-Za-z0-9])(?:access_token|refresh_token|token|password|passwd|secret|api_key|ticket|authorization|cookie)"?\s*[:=]\s*"?)([^"\s&,;)}\]]+)"#
    )

    /// Removes secrets from a log: `Bearer …` values and the values after `token`,
    /// `password`, `secret`, `api_key`, `ticket`, `authorization` and `cookie`.
    /// Keeps the last `maxLogBytes` bytes, starting at a whole line.
    static func redact(_ log: String) -> String {
        var text = log
        let utf8 = text.utf8
        if utf8.count > maxLogBytes {
            let start = utf8.index(utf8.endIndex, offsetBy: -maxLogBytes)
            text = String(decoding: utf8[start...], as: UTF8.self)
            if let newline = text.firstIndex(of: "\n") {
                text = String(text[text.index(after: newline)...])
            }
        }
        var range = NSRange(text.startIndex..., in: text)
        text = scheme.stringByReplacingMatches(in: text, range: range, withTemplate: "$1 [redacted]")
        range = NSRange(text.startIndex..., in: text)
        return keyValue.stringByReplacingMatches(in: text, range: range, withTemplate: "$1[redacted]")
    }

    /// This app's own log entries of the last 30 minutes (at most 800), or an empty
    /// string when the system does not give them.
    static func appLog() async -> String {
        await Task.detached(priority: .utility) { () -> String in
            guard let store = try? OSLogStore(scope: .currentProcessIdentifier) else { return "" }
            let since = store.position(date: Date().addingTimeInterval(-30 * 60))
            guard let entries = try? store.getEntries(at: since) else { return "" }
            let format = ISO8601DateFormatter()
            var lines: [String] = []
            for case let entry as OSLogEntryLog in entries {
                lines.append("\(format.string(from: entry.date)) \(entry.subsystem) \(entry.category): \(entry.composedMessage)")
                if lines.count > 1600 { lines.removeFirst(800) }
            }
            return lines.suffix(800).joined(separator: "\n")
        }.value
    }
}
