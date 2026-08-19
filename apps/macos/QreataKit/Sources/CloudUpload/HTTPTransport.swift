import Foundation

/// Abstracts the network transport used to execute requests, so this module
/// stays free of direct networking dependencies and is testable via fakes.
public protocol HTTPTransport: Sendable {
    /// Sends `request` with an optional `body`, returning (status, body, headers).
    func send(_ request: URLRequest, body: Data?) async throws -> (Int, Data, [String: String])
}
