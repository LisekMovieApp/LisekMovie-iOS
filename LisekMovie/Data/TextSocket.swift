import Foundation

/// A WebSocket connection to the server, read frame by frame.
protocol TextConnection: AnyObject {
    /// The next frame; nil when the connection is gone or says nothing for `patience` seconds.
    /// The connection is over after nil.
    func next(_ patience: Double) async -> String?
    func send(_ text: String) async
    func close()
}

/// `TextConnection` over the network; `hello` is its first frame.
final class TextSocket: TextConnection {
    private let socket: URLSessionWebSocketTask
    private let hello: String
    private var greeted = false
    private var pings: Task<Void, Never>?

    init(_ connections: URLSession, _ url: URL, hello: String) {
        // The API's http address, spoken to as a WebSocket.
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.scheme = url.scheme?.lowercased() == "https" ? "wss" : "ws"
        socket = connections.webSocketTask(with: parts?.url ?? url)
        self.hello = hello
        let socket = self.socket
        socket.resume()
        // A dead connection (the phone changed networks) is noticed by its silence.
        pings = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 45_000_000_000)
                if Task.isCancelled { return }
                let late = Task {
                    try await Task.sleep(nanoseconds: 20_000_000_000)
                    socket.cancel()
                }
                socket.sendPing { error in
                    late.cancel()
                    if error != nil { socket.cancel() }
                }
            }
        }
    }

    deinit { close() }

    func next(_ patience: Double) async -> String? {
        let socket = self.socket
        let late = Task {
            try await Task.sleep(nanoseconds: UInt64(patience * 1_000_000_000))
            socket.cancel()
        }
        defer { late.cancel() }
        return await withTaskCancellationHandler {
            if !greeted {
                greeted = true
                do { try await socket.send(.string(hello)) } catch { return nil }
            }
            while true {
                switch try? await socket.receive() {
                case .string(let text)?: return text
                case .data?: continue
                default: return nil
                }
            }
        } onCancel: {
            socket.cancel()
        }
    }

    func send(_ text: String) async { try? await socket.send(.string(text)) }

    func close() {
        pings?.cancel()
        socket.cancel(with: .normalClosure, reason: nil)
    }
}
