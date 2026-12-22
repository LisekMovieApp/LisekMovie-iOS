import Foundation
import UIKit

/// The tokens of one session. `refresh` is nil on servers without refresh tokens.
struct SessionTokens: Equatable {
    var access: String
    var refresh: String?
}

/// Where the tokens of each server are kept (on a phone: the Keychain).
protocol TokenKeeper: Sendable {
    func tokens(for serverId: String) -> SessionTokens?
    func save(_ tokens: SessionTokens?, for serverId: String)
}

struct KeychainTokens: TokenKeeper {
    func tokens(for serverId: String) -> SessionTokens? { ServerStore.tokens(for: serverId) }
    func save(_ tokens: SessionTokens?, for serverId: String) { ServerStore.setTokens(tokens, for: serverId) }
}

/// Renews a session whose access token the server refused as expired
/// (`POST /api/auth/refresh`).
///
/// A refresh token works once: presenting it twice ends the session. So all
/// calls refused with the same token share one renewal, and it goes on when
/// the call that started it is cancelled. Only a clear refusal (401) ends the
/// session; no connection or a busy server is reported as that.
actor SessionRenewer {
    enum Outcome {
        case renewed(String)
        /// The session may still be good: the server could not be asked.
        case failed(ApiError)
        /// The session is over.
        case refused
    }

    private let keeper: TokenKeeper
    /// Sends the refresh token; throws `ApiError`.
    private let send: @Sendable (_ refreshToken: String, _ base: URL) async throws -> LoginResponse
    /// By the refused access token.
    private var running: [String: Task<Outcome, Never>] = [:]

    init(keeper: TokenKeeper, send: @escaping @Sendable (String, URL) async throws -> LoginResponse) {
        self.keeper = keeper
        self.send = send
    }

    func renew(_ refused: Session) async -> Outcome {
        if let task = running[refused.token] { return await task.value }
        let task = Task { await self.renewNow(refused) }
        running[refused.token] = task
        let outcome = await task.value
        running[refused.token] = nil
        return outcome
    }

    private func renewNow(_ refused: Session) async -> Outcome {
        let id = refused.server.id
        guard let stored = keeper.tokens(for: id) else { return .refused }
        // Another call has already renewed the session.
        if stored.access != refused.token { return .renewed(stored.access) }
        guard let refresh = stored.refresh else { return .refused }
        // The answer carries the only valid tokens: ask for time to get it if
        // the app goes to the background now.
        let background = await UIApplication.shared.beginBackgroundTask(withName: "session-renewal")
        let answer: Result<LoginResponse, Error>
        do { answer = .success(try await send(refresh, refused.baseURL)) } catch { answer = .failure(error) }
        // Signed out, or signed in again, while the server answered: those tokens stay.
        let now = keeper.tokens(for: id)
        let outcome: Outcome
        if now != stored {
            outcome = now.map { .renewed($0.access) } ?? .refused
        } else {
            switch answer {
            case .success(let login):
                keeper.save(SessionTokens(access: login.token, refresh: login.refreshToken), for: id)
                outcome = .renewed(login.token)
            case .failure(let error):
                let e = error as? ApiError ?? .unreachable(error)
                if e.status == 401 {
                    // Spent or refused: never present it again.
                    keeper.save(SessionTokens(access: stored.access, refresh: nil), for: id)
                    outcome = .refused
                } else {
                    outcome = .failed(e)
                }
            }
        }
        await UIApplication.shared.endBackgroundTask(background)
        return outcome
    }
}
