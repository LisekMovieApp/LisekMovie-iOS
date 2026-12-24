import Foundation

/// Keeps the notification socket of one session open and hands over its commands.
final class RemoteSocket {
    /// The server and token to connect with; nil: nobody is signed in.
    let session: () -> (base: URL, token: String)?
    /// `/api/client/hello`.
    let hello: (URL) async throws -> ClientHello
    /// Any signed-in call: renews an expired token, and ends the app's session when the
    /// server ended it.
    let checkSession: () async throws -> Void
    let connect: (URL, String) -> TextConnection
    var wait: (Double) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }

    private var seen = SeenCommands()
    private var backoff = Backoff()
    /// The server says it is ready within this time.
    private static let helloSeconds = 20.0
    /// Without news the socket is opened again after this time; dead ones are found by pings.
    private static let silenceSeconds = 30 * 60.0

    private enum End { case lost, refused }

    init(
        session: @escaping () -> (base: URL, token: String)?,
        hello: @escaping (URL) async throws -> ClientHello,
        checkSession: @escaping () async throws -> Void,
        connect: @escaping (URL, String) -> TextConnection
    ) {
        self.session = session
        self.hello = hello
        self.checkSession = checkSession
        self.connect = connect
    }

    /// Listens until cancelled, until the session ends, or until the server turns out not to
    /// have the feature. `carryOut` says what became of a command; the server waits about
    /// 5 seconds for it.
    func listen(_ carryOut: (RemoteCommand) async -> RemoteOutcome) async {
        var known = false
        while !Task.isCancelled {
            guard let base = session()?.base else { return }
            do {
                if !known {
                    guard try await hello(base).has(RemoteProtocol.feature) else { return }
                    known = true
                }
                // Renews an expired token, and tells a session that has ended from one that
                // goes on with a newer token.
                try await checkSession()
                let started = Date()
                let end = await connection(base, carryOut)
                // The usual end after a token was renewed: go on at once.
                if end == .refused, Date().timeIntervalSince(started) > 30 { continue }
            } catch let e as ApiError {
                if e.isUnauthorized { return }
                // Older servers: 404, or the web panel's page instead of JSON.
                if !known, (200...499).contains(e.status), e.status != 429 { return }
            } catch {
                return
            }
            if Task.isCancelled { return }
            await wait(backoff.next())
        }
    }

    private func connection(_ base: URL, _ carryOut: (RemoteCommand) async -> RemoteOutcome) async -> End {
        guard let token = session()?.token, let url = ApiClient.join(base, "api/notifications/socket") else { return .lost }
        let socket = connect(url, RemoteProtocol.login(token: token, app: "ios"))
        defer { socket.close() }
        var patience = Self.helloSeconds
        while let text = await socket.next(patience) {
            switch RemoteProtocol.read(text) {
            case .ready:
                patience = Self.silenceSeconds
                backoff.reset()
            case .signedOut:
                return .refused
            case .command(let id, let command):
                if seen.add(id) { await socket.send(RemoteProtocol.ack(id, await carryOut(command))) }
            case .refused(let id, let reason):
                if seen.add(id) { await socket.send(RemoteProtocol.ack(id, reason)) }
            case .other:
                break
            }
        }
        return .lost
    }
}
