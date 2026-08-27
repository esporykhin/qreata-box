import Foundation
import Network

/// Minimal localhost HTTP listener used only for the OAuth loopback redirect leg
/// (RFC 8252): binds to `127.0.0.1` on a random port, accepts exactly one connection,
/// reads the request head, replies with a static confirmation page, and hands the raw
/// request line to whoever is awaiting `awaitRedirect()`.
///
/// Thin and untested by design (per the SDD ledger's ruling for live loopback/Keychain
/// pieces) — the parsing logic it feeds (`OAuthFlow.parseRedirect`) is unit-tested in
/// the `CloudUpload` module instead.
final class LoopbackServer: @unchecked Sendable {
    private var listener: NWListener?
    private let lock = NSLock()
    private var redirectContinuation: CheckedContinuation<String?, Never>?
    private var timeoutTask: Task<Void, Never>?

    init() {}

    /// Starts listening on `127.0.0.1` with an OS-assigned port; returns that port.
    func start() async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener

        let didResume = LockedFlag()
        return try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { state in
                guard didResume.trySet() else { return }
                switch state {
                case .ready:
                    guard let port = listener.port else {
                        continuation.resume(throwing: LoopbackServerError.noPort)
                        return
                    }
                    continuation.resume(returning: port.rawValue)
                case .failed(let error):
                    continuation.resume(throwing: error)
                default:
                    didResume.reset()
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            listener.start(queue: .main)
        }
    }

    /// Suspends until the redirect request arrives, `timeout` elapses, or the enclosing
    /// `Task` is cancelled — whichever comes first. Returns the raw request line (e.g.
    /// `"GET /?code=...&state=... HTTP/1.1"`), or `nil` on timeout/cancellation (in
    /// which case the listener has already been stopped). Guards against a user who
    /// abandons the browser tab: without this, the continuation — and the caller
    /// awaiting it — would hang forever.
    func awaitRedirect(timeout: Duration = .seconds(180)) async -> String? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
                self.lock.lock()
                self.redirectContinuation = continuation
                self.lock.unlock()

                self.timeoutTask = Task { [weak self] in
                    try? await Task.sleep(for: timeout)
                    guard !Task.isCancelled else { return }
                    self?.resumeRedirect(with: nil)
                    self?.stop()
                }
            }
        } onCancel: {
            resumeRedirect(with: nil)
            stop()
        }
    }

    /// Tears down the listener. Safe to call more than once.
    func stop() {
        lock.lock()
        let currentListener = listener
        listener = nil
        lock.unlock()
        currentListener?.cancel()
    }

    /// Resumes the pending `awaitRedirect()` continuation exactly once (a second call —
    /// from whichever of the redirect/timeout/cancel paths loses the race — is a no-op),
    /// and cancels the timeout task since it's no longer needed.
    private func resumeRedirect(with line: String?) {
        timeoutTask?.cancel()
        lock.lock()
        let continuation = redirectContinuation
        redirectContinuation = nil
        lock.unlock()
        continuation?.resume(returning: line)
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: .main)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
            guard let self, let data, let text = String(data: data, encoding: .utf8) else { return }
            let requestLine = text.components(separatedBy: "\r\n").first ?? text
            self.respond(on: connection)
            self.resumeRedirect(with: requestLine)
        }
    }

    private func respond(on connection: NWConnection) {
        let bodyText = QreataL10n.tr("drive.oauthDone")
        let body = "<html><body><p>\(bodyText)</p></body></html>"
        let response = "HTTP/1.1 200 OK\r\n"
            + "Content-Type: text/html; charset=utf-8\r\n"
            + "Content-Length: \(body.utf8.count)\r\n"
            + "Connection: close\r\n\r\n"
            + body
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}

enum LoopbackServerError: Error {
    case noPort
}

/// A thread-safe one-shot latch: `trySet()` returns `true` exactly once until `reset()`
/// is called. Used to guard a `CheckedContinuation` against being resumed twice from
/// `NWListener`'s state-update callback, which can fire on a background queue.
private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var isSet = false

    func trySet() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !isSet else { return false }
        isSet = true
        return true
    }

    func reset() {
        lock.lock()
        isSet = false
        lock.unlock()
    }
}
