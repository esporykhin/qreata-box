import Foundation
import CloudUpload

/// Live `HTTPTransport` conformance backed by `URLSession`. Deliberately thin: it just
/// executes the request and reports back (status, body, headers) — all retry/backoff/
/// refresh logic lives in `GoogleDriveController`, which is what gets unit-tested.
///
/// If `body` is supplied it overrides any `httpBody` already set on `request` (some
/// `CloudUpload` request builders set `httpBody` directly; callers may instead pass the
/// same data via `body` — either way this transport ends up sending it).
public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest, body: Data?) async throws -> (Int, Data, [String: String]) {
        var request = request
        if let body {
            request.httpBody = body
        }
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        var headers: [String: String] = [:]
        for (key, value) in httpResponse.allHeaderFields {
            if let key = key as? String, let value = value as? String {
                headers[key] = value
            }
        }
        return (httpResponse.statusCode, data, headers)
    }
}
