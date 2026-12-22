import Foundation
import Network

/// Listens for servers on the local network. Without the "Local Network" permission, or on
/// a network that blocks multicast, it just never reports one.
enum ServerFinder {
    static let serviceType = "_lisek._tcp"

    /// Announcements as they come in; the search runs while the stream is read.
    static func announcements() -> AsyncStream<Announcement> {
        AsyncStream { stream in
            let queue = DispatchQueue(label: "lisekmovie.discovery")
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: serviceType, domain: nil), using: NWParameters())
            browser.browseResultsChangedHandler = { _, changes in
                for change in changes {
                    let result: NWBrowser.Result
                    switch change {
                    case .added(let new): result = new
                    case .changed(_, let new, _): result = new
                    default: continue
                    }
                    Task {
                        if let found = await announcement(result) { stream.yield(found) }
                    }
                }
            }
            browser.stateUpdateHandler = { state in
                if case .failed = state { stream.finish() }
            }
            stream.onTermination = { _ in browser.cancel() }
            browser.start(queue: queue)
        }
    }

    private static func announcement(_ result: NWBrowser.Result) async -> Announcement? {
        guard case .service(let instance, _, _, _) = result.endpoint else { return nil }
        var txt: [String: String] = [:]
        if case .bonjour(let record) = result.metadata {
            for (key, value) in record.dictionary { txt[key.lowercased()] = value }
        }
        // IPv4 first: its addresses need no interface name.
        for version in [NWProtocolIP.Options.Version.v4, .any] {
            if let (ip, port) = await resolve(result.endpoint, version),
               let read = Announcement.read(instance: instance, ips: [ip], port: port, txt: txt) { return read }
        }
        return nil
    }

    /// Only touched on the connection's queue.
    private final class Answered: @unchecked Sendable { var yes = false }

    /// The address behind a service name: the system tells it once a connection is open.
    private static func resolve(_ endpoint: NWEndpoint, _ version: NWProtocolIP.Options.Version) async -> (String, Int)? {
        let parameters = NWParameters.tcp
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = version
        let connection = NWConnection(to: endpoint, using: parameters)
        let queue = DispatchQueue(label: "lisekmovie.resolve")
        return await withCheckedContinuation { done in
            let answered = Answered()
            @Sendable func answer(_ value: (String, Int)?) {
                guard !answered.yes else { return }
                answered.yes = true
                connection.cancel()
                done.resume(returning: value)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard case .hostPort(let host, let port)? = connection.currentPath?.remoteEndpoint else { return answer(nil) }
                    switch host {
                    case .ipv4(let ip): answer(("\(ip)", Int(port.rawValue)))
                    case .ipv6(let ip): answer(("\(ip)", Int(port.rawValue)))
                    default: answer(nil)
                    }
                case .failed, .cancelled: answer(nil)
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 6) { answer(nil) }
        }
    }
}
