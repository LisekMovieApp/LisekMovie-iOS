import Foundation

/// Media that needs the session header, read piece by piece.
extension ApiClient {
    /// Bytes `range` of a file of the signed-in server.
    func part(_ url: URL, _ range: ClosedRange<Int64>) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound)", forHTTPHeaderField: "Range")
        let answer = try await signed(request)
        guard (200..<300).contains(answer.1.statusCode) else { throw ApiError(status: answer.1.statusCode) }
        return answer
    }

    /// A stream the server makes while it is read.
    func stream(_ url: URL) async throws -> URLSession.AsyncBytes {
        // Any signed-in call first: it renews a token that has expired.
        if await endsSoon() { _ = try await me() }
        guard let token = session?.token else { throw ApiError(status: 401) }
        var request = URLRequest(url: url)
        request.setValue(authorization(token), forHTTPHeaderField: "Authorization")
        let (bytes, response) = try await urlSession.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw ApiError(status: status) }
        return bytes
    }
}
