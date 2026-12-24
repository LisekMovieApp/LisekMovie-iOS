import Foundation

/// An error whose text is shown to the user as is.
struct UserMessage: Error {
    let text: String
    /// Too many attempts: no new try before this moment.
    let until: Date?

    init(_ text: String) {
        self.text = text
        until = nil
    }

    init(_ error: ApiError, now: Date = Date()) {
        text = error.userMessage
        let limited = error.status == 429 || error.code == "account_locked"
        until = limited ? error.retryAfter.map { now.addingTimeInterval(Double($0)) } : nil
    }

    /// Whole seconds to wait; 0 when a new try is allowed.
    func secondsLeft(at now: Date) -> Int {
        until.map { max(0, Int($0.timeIntervalSince(now).rounded(.up))) } ?? 0
    }

    /// The text with the wait counted down; nil once the wait is over.
    func text(at now: Date) -> String? {
        guard until != nil else { return text }
        let left = secondsLeft(at: now)
        return left > 0 ? L.f("error_too_many_attempts_wait", ApiError.waitText(left)) : nil
    }
}
