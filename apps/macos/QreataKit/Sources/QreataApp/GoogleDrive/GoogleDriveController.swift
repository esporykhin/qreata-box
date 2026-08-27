import Foundation
import CloudUpload
import Recorder

/// Google Drive connection state surfaced to the «Аккаунты» settings tab.
public enum ConnectionState: Equatable {
    case disconnected
    case connecting
    case connected(email: String)
    case missingClientID
}

/// Upload progress surfaced to the export sheet.
public enum UploadProgress: Equatable {
    case running(Double)
    case done(link: String)
    case failed(String)
}

/// The persisted OAuth token payload, stored as a single JSON blob in Keychain.
public struct StoredTokens: Codable, Equatable {
    public var access: String
    public var refresh: String
    public var expiryDate: Date
    public var email: String

    public init(access: String, refresh: String, expiryDate: Date, email: String) {
        self.access = access
        self.refresh = refresh
        self.expiryDate = expiryDate
        self.email = email
    }
}

/// Abstracts token persistence so `GoogleDriveController` is testable without touching
/// the real Keychain. `KeychainTokenStore` is the live conformance.
public protocol TokenStoring {
    func save(_ tokens: StoredTokens) throws
    func load() -> StoredTokens?
    func delete()
}

/// Russian, user-facing failure reasons raised by the live OAuth/upload helpers below.
private enum GoogleDriveError: LocalizedError {
    case authorizationFailed
    case authorizationTimedOut
    case tokenExchangeFailed
    case refreshFailed
    case emailFailed
    case permissionFailed
    case linkFailed
    case fileUnreadable
    case uploadInitFailed
    case uploadFailedAfterRetries
    case keychainSaveFailed

    var errorDescription: String? {
        switch self {
        case .authorizationFailed: return QreataL10n.tr("drive.authorizationFailed")
        case .authorizationTimedOut: return QreataL10n.tr("drive.authorizationTimedOut")
        case .tokenExchangeFailed: return QreataL10n.tr("drive.tokenExchangeFailed")
        case .refreshFailed: return QreataL10n.tr("drive.refreshFailed")
        case .emailFailed: return QreataL10n.tr("drive.emailFailed")
        case .permissionFailed: return QreataL10n.tr("drive.permissionFailed")
        case .linkFailed: return QreataL10n.tr("drive.linkFailed")
        case .fileUnreadable: return QreataL10n.tr("drive.fileUnreadable")
        case .uploadInitFailed: return QreataL10n.tr("drive.uploadInitFailed")
        case .uploadFailedAfterRetries: return QreataL10n.tr("drive.uploadFailedAfterRetries")
        case .keychainSaveFailed: return QreataL10n.tr("drive.keychainSaveFailed")
        }
    }
}

/// Drives the whole Google Drive integration: OAuth connect/disconnect and resumable
/// upload, on top of the pure `CloudUpload` module. The interactive OAuth step (opening
/// a browser, waiting for the loopback redirect) is injected via `authorizer` so
/// `connect()` is fully testable with fakes — the live default performs
/// PKCE → `LoopbackServer.start` → open browser URL via `openURL` → `awaitRedirect` →
/// `OAuthFlow.parseRedirect`.
@MainActor
public final class GoogleDriveController: ObservableObject {
    @Published public private(set) var connectionState: ConnectionState
    @Published public private(set) var upload: UploadProgress?
    /// Russian message for the most recent `connect()` failure, `nil` once it succeeds
    /// (or hasn't been attempted). Separate from `connectionState` because a failed
    /// attempt restores the *previous* state (e.g. still `.connected` on a reconnect
    /// that timed out) rather than always falling back to `.disconnected`.
    @Published public private(set) var connectError: String?

    /// Maximum number of retries for a single chunk on a retriable (5xx or transient
    /// network) failure.
    private static let maxChunkRetryAttempts = 3

    /// `URLError` codes that represent a transient network drop (dropped connection,
    /// timeout, host unreachable, offline) rather than a permanent failure — these route
    /// through the same `retrySameChunk` path as a 5xx response.
    private static let retriableNetworkErrorCodes: Set<URLError.Code> = [
        .networkConnectionLost, .timedOut, .cannotConnectToHost, .notConnectedToInternet
    ]

    private let clientIDProvider: () -> String?
    private let clientSecretProvider: () -> String?
    private let transport: HTTPTransport
    private let tokens: TokenStoring
    private let openURL: (URL) -> Void
    private let authorizer: (String, String, String, @escaping (URL) -> Void) async throws -> (code: String, redirectURI: String)
    private let retryDelay: (Int) async -> Void

    /// Production entry point: live loopback OAuth, no test seams exposed.
    public convenience init(
        clientIDProvider: @escaping () -> String?,
        clientSecretProvider: @escaping () -> String? = { nil },
        transport: HTTPTransport,
        tokens: TokenStoring,
        openURL: @escaping (URL) -> Void
    ) {
        self.init(
            clientIDProvider: clientIDProvider,
            clientSecretProvider: clientSecretProvider,
            transport: transport,
            tokens: tokens,
            openURL: openURL,
            authorizer: GoogleDriveController.liveAuthorize,
            retryDelay: GoogleDriveController.liveRetryDelay
        )
    }

    /// Test/DI entry point: `authorizer` replaces the browser+loopback interaction,
    /// `retryDelay` replaces the real backoff sleep.
    init(
        clientIDProvider: @escaping () -> String?,
        clientSecretProvider: @escaping () -> String? = { nil },
        transport: HTTPTransport,
        tokens: TokenStoring,
        openURL: @escaping (URL) -> Void,
        authorizer: @escaping (String, String, String, @escaping (URL) -> Void) async throws -> (code: String, redirectURI: String),
        retryDelay: @escaping (Int) async -> Void
    ) {
        self.clientIDProvider = clientIDProvider
        self.clientSecretProvider = clientSecretProvider
        self.transport = transport
        self.tokens = tokens
        self.openURL = openURL
        self.authorizer = authorizer
        self.retryDelay = retryDelay
        if let stored = tokens.load() {
            self.connectionState = .connected(email: stored.email)
        } else if let clientID = clientIDProvider(), !clientID.isEmpty {
            self.connectionState = .disconnected
        } else {
            // No Client ID baked into this build (`QreataGoogleClientID` Info.plist key
            // empty/missing) — surface `.missingClientID` immediately rather than waiting
            // for a doomed `connect()` attempt, so `AccountsScreenView` can show its
            // "coming soon" message right away instead of a connect button that would
            // always fail.
            self.connectionState = .missingClientID
        }
    }

    // MARK: - Connect / disconnect

    /// Runs the full PKCE + loopback-redirect OAuth dance (via `authorizer`), exchanges
    /// the resulting code for tokens, fetches the account email, and persists tokens.
    public func connect() async {
        guard let clientID = clientIDProvider(), !clientID.isEmpty else {
            connectionState = .missingClientID
            return
        }
        let previousState = connectionState
        connectionState = .connecting
        connectError = nil

        let verifier = PKCE.generateVerifier()
        let challenge = PKCE.challenge(for: verifier)
        let state = PKCE.generateVerifier()

        do {
            let (code, redirectURI) = try await authorizer(clientID, challenge, state, openURL)
            let config = OAuthConfig(clientID: clientID, redirectURI: redirectURI, clientSecret: clientSecretProvider())
            let request = OAuthFlow.tokenRequest(config: config, code: code, verifier: verifier)
            let (status, body, _) = try await transport.send(request, body: nil)
            guard status == 200, let token = TokenResponse.parse(body), let refresh = token.refreshToken else {
                throw GoogleDriveError.tokenExchangeFailed
            }
            let email = try await fetchEmail(accessToken: token.accessToken)
            let stored = StoredTokens(
                access: token.accessToken,
                refresh: refresh,
                expiryDate: Date().addingTimeInterval(TimeInterval(token.expiresIn)),
                email: email
            )
            do {
                try tokens.save(stored)
            } catch {
                throw GoogleDriveError.keychainSaveFailed
            }
            connectionState = .connected(email: email)
            connectError = nil
        } catch is CancellationError {
            connectionState = previousState
            connectError = GoogleDriveError.authorizationTimedOut.errorDescription
        } catch let error as LocalizedError {
            connectionState = previousState
            connectError = error.errorDescription ?? QreataL10n.tr("drive.connectFailed")
        } catch {
            connectionState = previousState
            connectError = QreataL10n.tr("drive.connectFailed")
        }
    }

    /// Deletes the stored tokens and returns to `.disconnected`.
    public func disconnect() {
        tokens.delete()
        connectionState = .disconnected
        upload = nil
    }

    /// Clears `upload` back to `nil` — called by the export sheet each time it starts a
    /// fresh export, so a previous export's leftover `.done`/`.failed` upload state
    /// doesn't linger onto the next one (`GoogleDriveController` outlives any single
    /// export sheet presentation: it's owned by `EditorWindowView`, not the sheet).
    public func resetUpload() {
        upload = nil
    }

    // MARK: - Upload

    /// Uploads `url` (read in 8 MiB chunks, never fully loaded into memory) as `name`,
    /// then sets anyone-reader permission and fetches `webViewLink`. Publishes progress
    /// via `upload`. Cooperatively cancellable: cancel the enclosing `Task` to abort —
    /// this publishes `.failed("Отменено")`.
    public func uploadFile(at url: URL, name: String) async {
        guard let clientID = clientIDProvider(), !clientID.isEmpty else {
            connectionState = .missingClientID
            return
        }
        guard let stored = tokens.load() else {
            upload = .failed(QreataL10n.tr("drive.accountNotConnected"))
            return
        }

        upload = .running(0)

        do {
            var trackedTokens = try await validAccessToken(from: stored, clientID: clientID)
            var accessToken = trackedTokens.access

            guard let fileSize = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int else {
                throw GoogleDriveError.fileUnreadable
            }

            let initRequest = ResumableUpload.initRequest(accessToken: accessToken, fileName: name, mimeType: mimeType(for: url))
            let (initStatus, _, initHeaders) = try await transport.send(initRequest, body: nil)
            guard initStatus == 200,
                  let location = headerValue(initHeaders, "Location"),
                  let sessionURL = URL(string: location) else {
                throw GoogleDriveError.uploadInitFailed
            }

            let handle: FileHandle
            do {
                handle = try FileHandle(forReadingFrom: url)
            } catch {
                throw GoogleDriveError.fileUnreadable
            }
            defer { try? handle.close() }

            var offset = 0
            var fileID: String?

            while fileID == nil {
                if Task.isCancelled {
                    upload = .failed(QreataL10n.tr("drive.cancelled"))
                    return
                }
                try handle.seek(toOffset: UInt64(offset))
                let chunk = handle.readData(ofLength: ResumableUpload.chunkSize)
                guard !chunk.isEmpty else { break }

                var attempt = 0
                var refreshedForChunk = false

                chunkLoop: while true {
                    if Task.isCancelled {
                        upload = .failed(QreataL10n.tr("drive.cancelled"))
                        return
                    }
                    let chunkRequest = ResumableUpload.chunkRequest(sessionURL: sessionURL, chunk: chunk, offset: offset, total: fileSize)
                    let outcome: ChunkOutcome
                    do {
                        let (status, body, headers) = try await transport.send(chunkRequest, body: chunk)
                        outcome = ResumableUpload.interpret(status: status, headers: headers, body: body, sentUpTo: offset + chunk.count)
                    } catch let urlError as URLError where Self.retriableNetworkErrorCodes.contains(urlError.code) {
                        // A real dropped connection/timeout never reaches
                        // `ResumableUpload.interpret` (no HTTP response at all) — route it
                        // through the same bounded chunk-retry path as a 5xx response.
                        outcome = .retrySameChunk
                    }

                    switch outcome {
                    case .continueFrom(let next):
                        offset = next
                        upload = .running(Double(offset) / Double(fileSize))
                        break chunkLoop
                    case .done(let id):
                        fileID = id
                        break chunkLoop
                    case .needsAuthRefresh:
                        guard !refreshedForChunk else { throw GoogleDriveError.refreshFailed }
                        refreshedForChunk = true
                        trackedTokens = try await refreshAndPersist(stored: trackedTokens, clientID: clientID)
                        accessToken = trackedTokens.access
                    case .retrySameChunk:
                        attempt += 1
                        guard attempt <= Self.maxChunkRetryAttempts else {
                            throw GoogleDriveError.uploadFailedAfterRetries
                        }
                        await retryDelay(attempt)
                    case .failed(let message):
                        upload = .failed(QreataL10n.format("drive.uploadRejected", message))
                        return
                    }
                }
            }

            guard let finalFileID = fileID else {
                throw GoogleDriveError.uploadFailedAfterRetries
            }

            // A long chunked upload can outlast the access token: re-check expiry (the
            // same proactive-refresh helper used before the upload started) before each
            // post-upload call, and additionally retry once on a 401 from the call itself
            // in case the token expired mid-flight despite the proactive check.
            trackedTokens = try await validAccessToken(from: trackedTokens, clientID: clientID)
            accessToken = trackedTokens.access
            try await setAnyoneReaderPermissionWithReauth(fileID: finalFileID, accessToken: &accessToken, trackedTokens: &trackedTokens, clientID: clientID)

            trackedTokens = try await validAccessToken(from: trackedTokens, clientID: clientID)
            accessToken = trackedTokens.access
            let link = try await fetchWebViewLinkWithReauth(fileID: finalFileID, accessToken: &accessToken, trackedTokens: &trackedTokens, clientID: clientID)
            upload = .done(link: link)
        } catch is CancellationError {
            upload = .failed(QreataL10n.tr("drive.cancelled"))
        } catch let urlError as URLError where urlError.code == .cancelled {
            upload = .failed(QreataL10n.tr("drive.cancelled"))
        } catch let error as LocalizedError {
            upload = .failed(error.errorDescription ?? QreataL10n.tr("drive.uploadFailed"))
        } catch {
            upload = .failed(QreataL10n.tr("drive.uploadFailed"))
        }
    }

    // MARK: - Token refresh

    /// Returns `stored` unchanged if its access token is still valid, otherwise refreshes
    /// and persists it — the single proactive-refresh helper reused both before the
    /// upload starts and again before each post-upload API call (permission/webViewLink).
    private func validAccessToken(from stored: StoredTokens, clientID: String) async throws -> StoredTokens {
        if stored.expiryDate > Date() {
            return stored
        }
        return try await refreshAndPersist(stored: stored, clientID: clientID)
    }

    private func refreshAndPersist(stored: StoredTokens, clientID: String) async throws -> StoredTokens {
        // `redirectURI` is irrelevant to a refresh-token grant (see OAuthFlow.refreshRequest).
        let config = OAuthConfig(clientID: clientID, redirectURI: "", clientSecret: clientSecretProvider())
        let request = OAuthFlow.refreshRequest(config: config, refreshToken: stored.refresh)
        let (status, body, _) = try await transport.send(request, body: nil)
        guard status == 200, let token = TokenResponse.parse(body) else {
            throw GoogleDriveError.refreshFailed
        }
        let updated = StoredTokens(
            access: token.accessToken,
            refresh: token.refreshToken ?? stored.refresh,
            expiryDate: Date().addingTimeInterval(TimeInterval(token.expiresIn)),
            email: stored.email
        )
        do {
            try tokens.save(updated)
        } catch {
            // The refreshed access token is still valid and usable for the rest of
            // this operation (upload chunk/permission/link calls), so a persistence
            // failure here shouldn't abort an otherwise-successful upload — but it
            // does mean the *next* app launch will fall back to the stale refresh
            // token in Keychain, or force a reconnect. Best-effort log only; smallest
            // honest behavior short of failing a working upload over a Keychain write.
            FileLog.log("GoogleDriveController: failed to persist refreshed tokens to Keychain: \(error)")
        }
        return updated
    }

    // MARK: - Drive API calls

    private func fetchEmail(accessToken: String) async throws -> String {
        var request = URLRequest(url: URL(string: "https://www.googleapis.com/drive/v3/about?fields=user")!)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (status, body, _) = try await transport.send(request, body: nil)
        guard status == 200,
              let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let user = json["user"] as? [String: Any],
              let email = user["emailAddress"] as? String else {
            throw GoogleDriveError.emailFailed
        }
        return email
    }

    private func setAnyoneReaderPermission(fileID: String, accessToken: String) async throws -> Int {
        var request = URLRequest(url: URL(string: "https://www.googleapis.com/drive/v3/files/\(fileID)/permissions")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        let body = try JSONSerialization.data(withJSONObject: ["role": "reader", "type": "anyone"])
        let (status, _, _) = try await transport.send(request, body: body)
        return status
    }

    /// Wraps `setAnyoneReaderPermission` with a single reauth-and-retry: a 401 (token
    /// expired mid-upload despite the proactive `validAccessToken` check just before this
    /// call) refreshes once and retries the request before giving up.
    private func setAnyoneReaderPermissionWithReauth(
        fileID: String, accessToken: inout String, trackedTokens: inout StoredTokens, clientID: String
    ) async throws {
        var status = try await setAnyoneReaderPermission(fileID: fileID, accessToken: accessToken)
        if status == 401 {
            trackedTokens = try await refreshAndPersist(stored: trackedTokens, clientID: clientID)
            accessToken = trackedTokens.access
            status = try await setAnyoneReaderPermission(fileID: fileID, accessToken: accessToken)
        }
        guard status == 200 || status == 201 else {
            throw GoogleDriveError.permissionFailed
        }
    }

    private func fetchWebViewLink(fileID: String, accessToken: String) async throws -> (Int, String?) {
        var request = URLRequest(url: URL(string: "https://www.googleapis.com/drive/v3/files/\(fileID)?fields=webViewLink")!)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (status, body, _) = try await transport.send(request, body: nil)
        let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
        return (status, json?["webViewLink"] as? String)
    }

    /// Wraps `fetchWebViewLink` with the same single reauth-and-retry as
    /// `setAnyoneReaderPermissionWithReauth`.
    private func fetchWebViewLinkWithReauth(
        fileID: String, accessToken: inout String, trackedTokens: inout StoredTokens, clientID: String
    ) async throws -> String {
        var (status, link) = try await fetchWebViewLink(fileID: fileID, accessToken: accessToken)
        if status == 401 {
            trackedTokens = try await refreshAndPersist(stored: trackedTokens, clientID: clientID)
            accessToken = trackedTokens.access
            (status, link) = try await fetchWebViewLink(fileID: fileID, accessToken: accessToken)
        }
        guard status == 200, let link else {
            throw GoogleDriveError.linkFailed
        }
        return link
    }

    // MARK: - Helpers

    private func mimeType(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "mov": return "video/quicktime"
        default: return "video/mp4"
        }
    }

    private func headerValue(_ headers: [String: String], _ name: String) -> String? {
        if let value = headers[name] { return value }
        return headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    // MARK: - Live OAuth authorizer

    /// Live default `authorizer`: starts a one-shot loopback listener, opens the
    /// authorization URL in the user's browser, waits for the redirect, and parses out
    /// the authorization code. Returns the code plus the loopback redirect URI actually
    /// used (needed to build a matching token-exchange request).
    private static func liveAuthorize(
        clientID: String,
        challenge: String,
        state: String,
        openURL: @escaping (URL) -> Void
    ) async throws -> (code: String, redirectURI: String) {
        let server = LoopbackServer()
        let port = try await server.start()
        let redirectURI = "http://127.0.0.1:\(port)"
        let config = OAuthConfig(clientID: clientID, redirectURI: redirectURI)
        let authorizationURL = OAuthFlow.authorizationURL(config: config, challenge: challenge, state: state)
        openURL(authorizationURL)
        guard let requestLine = await server.awaitRedirect() else {
            // nil covers both a 3-minute timeout and the enclosing Task being
            // cancelled — either way the listener is already stopped.
            throw GoogleDriveError.authorizationTimedOut
        }
        server.stop()
        guard let code = OAuthFlow.parseRedirect(requestLine: requestLine, expectedState: state) else {
            throw GoogleDriveError.authorizationFailed
        }
        return (code, redirectURI)
    }

    private static func liveRetryDelay(_ attempt: Int) async {
        let capped = min(attempt, 5)
        try? await Task.sleep(nanoseconds: UInt64(capped) * 500_000_000)
    }
}
