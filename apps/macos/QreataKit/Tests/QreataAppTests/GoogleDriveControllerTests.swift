import XCTest
import CloudUpload
@testable import QreataApp

private final class FakeTransport: HTTPTransport, @unchecked Sendable {
    struct Call {
        let request: URLRequest
        let body: Data?
    }

    /// A queued transport outcome: either a normal (status, body, headers) response, or
    /// an error thrown from `send` — used to simulate real network drops (`URLError`),
    /// which never reach `ResumableUpload.interpret` since there's no HTTP response.
    enum Step {
        case response(Int, Data, [String: String])
        case error(Error)
    }

    private(set) var calls: [Call] = []
    private var steps: [Step]

    init(responses: [(Int, Data, [String: String])]) {
        self.steps = responses.map { .response($0.0, $0.1, $0.2) }
    }

    init(steps: [Step]) {
        self.steps = steps
    }

    func send(_ request: URLRequest, body: Data?) async throws -> (Int, Data, [String: String]) {
        calls.append(Call(request: request, body: body))
        guard !steps.isEmpty else { return (500, Data(), [:]) }
        switch steps.removeFirst() {
        case .response(let status, let responseBody, let headers):
            return (status, responseBody, headers)
        case .error(let error):
            throw error
        }
    }
}

private final class FakeTokenStore: TokenStoring, @unchecked Sendable {
    struct SaveError: Error {}

    private(set) var saved: [StoredTokens] = []
    private(set) var deleteCalled = false
    var stored: StoredTokens?
    /// When `true`, `save(_:)` throws instead of persisting — simulates a Keychain
    /// write failure without touching `stored`.
    var failSave = false

    init(initial: StoredTokens? = nil) {
        self.stored = initial
    }

    func save(_ tokens: StoredTokens) throws {
        guard !failSave else { throw SaveError() }
        stored = tokens
        saved.append(tokens)
    }

    func load() -> StoredTokens? { stored }

    func delete() {
        deleteCalled = true
        stored = nil
    }
}

@MainActor
final class GoogleDriveControllerTests: XCTestCase {
    private func makeController(
        clientID: String? = "client-id",
        transport: HTTPTransport,
        tokens: TokenStoring,
        authorizer: @escaping (String, String, String, @escaping (URL) -> Void) async throws -> (code: String, redirectURI: String) = { _, _, _, _ in ("test-code", "http://127.0.0.1:1") },
        retryDelay: @escaping (Int) async -> Void = { _ in }
    ) -> GoogleDriveController {
        GoogleDriveController(
            clientIDProvider: { clientID },
            transport: transport,
            tokens: tokens,
            openURL: { _ in },
            authorizer: authorizer,
            retryDelay: retryDelay
        )
    }

    private func makeTempFile(bytes: Int = 1024) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        try Data(repeating: 0x1, count: bytes).write(to: url)
        return url
    }

    // MARK: - connect()

    func testConnectMissingClientIDWhenProviderReturnsNil() async {
        let controller = makeController(clientID: nil, transport: FakeTransport(responses: []), tokens: FakeTokenStore())
        await controller.connect()
        XCTAssertEqual(controller.connectionState, .missingClientID)
    }

    func testConnectMissingClientIDWhenProviderReturnsEmpty() async {
        let controller = makeController(clientID: "", transport: FakeTransport(responses: []), tokens: FakeTokenStore())
        await controller.connect()
        XCTAssertEqual(controller.connectionState, .missingClientID)
    }

    func testConnectSuccessPublishesConnectedWithEmailAndSavesTokens() async {
        let tokenJSON = Data("{\"access_token\":\"acc\",\"refresh_token\":\"ref\",\"expires_in\":3600}".utf8)
        let aboutJSON = Data("{\"user\":{\"emailAddress\":\"me@example.com\"}}".utf8)
        let transport = FakeTransport(responses: [(200, tokenJSON, [:]), (200, aboutJSON, [:])])
        let tokens = FakeTokenStore()
        let controller = makeController(transport: transport, tokens: tokens)

        await controller.connect()

        XCTAssertEqual(controller.connectionState, .connected(email: "me@example.com"))
        XCTAssertEqual(tokens.stored?.email, "me@example.com")
        XCTAssertEqual(tokens.stored?.access, "acc")
        XCTAssertEqual(tokens.stored?.refresh, "ref")
    }

    func testConnectFailsGracefullyWhenTokenExchangeFails() async {
        let transport = FakeTransport(responses: [(400, Data(), [:])])
        let tokens = FakeTokenStore()
        let controller = makeController(transport: transport, tokens: tokens)

        await controller.connect()

        XCTAssertEqual(controller.connectionState, .disconnected)
        XCTAssertNil(tokens.stored)
    }

    func testConnectFailsGracefullyWhenAuthorizerThrows() async {
        struct AuthError: Error {}
        let tokens = FakeTokenStore()
        let controller = makeController(
            transport: FakeTransport(responses: []),
            tokens: tokens,
            authorizer: { _, _, _, _ in throw AuthError() }
        )

        await controller.connect()

        XCTAssertEqual(controller.connectionState, .disconnected)
    }

    // MARK: - initial state / disconnect()

    func testInitialStateRestoresConnectedFromStoredTokens() {
        let stored = StoredTokens(access: "a", refresh: "r", expiryDate: Date().addingTimeInterval(3600), email: "x@example.com")
        let controller = makeController(transport: FakeTransport(responses: []), tokens: FakeTokenStore(initial: stored))
        XCTAssertEqual(controller.connectionState, .connected(email: "x@example.com"))
    }

    func testInitialStateIsDisconnectedWhenClientIDIsPresentAndNoStoredTokens() {
        let controller = makeController(transport: FakeTransport(responses: []), tokens: FakeTokenStore())
        XCTAssertEqual(controller.connectionState, .disconnected)
    }

    /// No `QreataGoogleClientID` baked into this build — `AccountsScreenView` should show
    /// its "coming soon" message immediately, without the user having to tap a connect
    /// button that would always fail.
    func testInitialStateIsMissingClientIDWhenClientIDIsAbsent() {
        let controller = makeController(clientID: nil, transport: FakeTransport(responses: []), tokens: FakeTokenStore())
        XCTAssertEqual(controller.connectionState, .missingClientID)
    }

    func testInitialStateIsMissingClientIDWhenClientIDIsEmpty() {
        let controller = makeController(clientID: "", transport: FakeTransport(responses: []), tokens: FakeTokenStore())
        XCTAssertEqual(controller.connectionState, .missingClientID)
    }

    func testDisconnectDeletesTokensAndPublishesDisconnected() {
        let stored = StoredTokens(access: "a", refresh: "r", expiryDate: Date().addingTimeInterval(3600), email: "x@example.com")
        let tokens = FakeTokenStore(initial: stored)
        let controller = makeController(transport: FakeTransport(responses: []), tokens: tokens)

        controller.disconnect()

        XCTAssertEqual(controller.connectionState, .disconnected)
        XCTAssertTrue(tokens.deleteCalled)
    }

    // MARK: - uploadFile()

    func testUploadFailsWhenNotConnected() async throws {
        let tempURL = try makeTempFile()
        defer { try? FileManager.default.removeItem(at: tempURL) }
        let controller = makeController(transport: FakeTransport(responses: []), tokens: FakeTokenStore())

        await controller.uploadFile(at: tempURL, name: "clip.mp4")

        XCTAssertEqual(controller.upload, .failed("Аккаунт не подключён"))
    }

    func testUploadSuccessPublishesDoneWithLink() async throws {
        let tempURL = try makeTempFile()
        defer { try? FileManager.default.removeItem(at: tempURL) }
        let stored = StoredTokens(access: "acc", refresh: "ref", expiryDate: Date().addingTimeInterval(3600), email: "me@example.com")
        let initHeaders = ["Location": "https://www.googleapis.com/upload/drive/v3/files?upload_id=xyz"]
        let doneJSON = Data("{\"id\":\"file123\"}".utf8)
        let linkJSON = Data("{\"webViewLink\":\"https://drive.google.com/file123\"}".utf8)
        let transport = FakeTransport(responses: [
            (200, Data(), initHeaders),
            (200, doneJSON, [:]),
            (200, Data(), [:]),
            (200, linkJSON, [:])
        ])
        let controller = makeController(transport: transport, tokens: FakeTokenStore(initial: stored))

        await controller.uploadFile(at: tempURL, name: "clip.mp4")

        XCTAssertEqual(controller.upload, .done(link: "https://drive.google.com/file123"))
    }

    func testUploadRefreshesTokenOn401ThenResumesSameChunk() async throws {
        let tempURL = try makeTempFile()
        defer { try? FileManager.default.removeItem(at: tempURL) }
        let stored = StoredTokens(access: "expired-acc", refresh: "ref", expiryDate: Date().addingTimeInterval(3600), email: "me@example.com")
        let tokens = FakeTokenStore(initial: stored)
        let initHeaders = ["Location": "https://www.googleapis.com/upload/drive/v3/files?upload_id=xyz"]
        let refreshJSON = Data("{\"access_token\":\"new-acc\",\"expires_in\":3600}".utf8)
        let doneJSON = Data("{\"id\":\"file123\"}".utf8)
        let linkJSON = Data("{\"webViewLink\":\"https://drive.google.com/file123\"}".utf8)
        let transport = FakeTransport(responses: [
            (200, Data(), initHeaders),
            (401, Data(), [:]),
            (200, refreshJSON, [:]),
            (200, doneJSON, [:]),
            (200, Data(), [:]),
            (200, linkJSON, [:])
        ])
        let controller = makeController(transport: transport, tokens: tokens)

        await controller.uploadFile(at: tempURL, name: "clip.mp4")

        XCTAssertEqual(controller.upload, .done(link: "https://drive.google.com/file123"))
        XCTAssertEqual(tokens.stored?.access, "new-acc")
    }

    func testUploadRetriesOnServerErrorThenSucceeds() async throws {
        let tempURL = try makeTempFile()
        defer { try? FileManager.default.removeItem(at: tempURL) }
        let stored = StoredTokens(access: "acc", refresh: "ref", expiryDate: Date().addingTimeInterval(3600), email: "me@example.com")
        let initHeaders = ["Location": "https://www.googleapis.com/upload/drive/v3/files?upload_id=xyz"]
        let doneJSON = Data("{\"id\":\"file123\"}".utf8)
        let linkJSON = Data("{\"webViewLink\":\"https://drive.google.com/file123\"}".utf8)
        let transport = FakeTransport(responses: [
            (200, Data(), initHeaders),
            (503, Data(), [:]),
            (503, Data(), [:]),
            (200, doneJSON, [:]),
            (200, Data(), [:]),
            (200, linkJSON, [:])
        ])
        var delayCalls = 0
        let controller = makeController(transport: transport, tokens: FakeTokenStore(initial: stored), retryDelay: { _ in delayCalls += 1 })

        await controller.uploadFile(at: tempURL, name: "clip.mp4")

        XCTAssertEqual(controller.upload, .done(link: "https://drive.google.com/file123"))
        XCTAssertEqual(delayCalls, 2)
    }

    func testUploadRetriesOnTransientNetworkErrorThenSucceeds() async throws {
        let tempURL = try makeTempFile()
        defer { try? FileManager.default.removeItem(at: tempURL) }
        let stored = StoredTokens(access: "acc", refresh: "ref", expiryDate: Date().addingTimeInterval(3600), email: "me@example.com")
        let initHeaders = ["Location": "https://www.googleapis.com/upload/drive/v3/files?upload_id=xyz"]
        let doneJSON = Data("{\"id\":\"file123\"}".utf8)
        let linkJSON = Data("{\"webViewLink\":\"https://drive.google.com/file123\"}".utf8)
        let transport = FakeTransport(steps: [
            .response(200, Data(), initHeaders),
            .error(URLError(.networkConnectionLost)),
            .error(URLError(.networkConnectionLost)),
            .response(200, doneJSON, [:]),
            .response(200, Data(), [:]),
            .response(200, linkJSON, [:])
        ])
        var delayCalls = 0
        let controller = makeController(transport: transport, tokens: FakeTokenStore(initial: stored), retryDelay: { _ in delayCalls += 1 })

        await controller.uploadFile(at: tempURL, name: "clip.mp4")

        XCTAssertEqual(controller.upload, .done(link: "https://drive.google.com/file123"))
        XCTAssertEqual(delayCalls, 2)
    }

    func testUploadFailsAfterExceedingRetryAttempts() async throws {
        let tempURL = try makeTempFile()
        defer { try? FileManager.default.removeItem(at: tempURL) }
        let stored = StoredTokens(access: "acc", refresh: "ref", expiryDate: Date().addingTimeInterval(3600), email: "me@example.com")
        let initHeaders = ["Location": "https://www.googleapis.com/upload/drive/v3/files?upload_id=xyz"]
        let transport = FakeTransport(responses: [
            (200, Data(), initHeaders),
            (503, Data(), [:]),
            (503, Data(), [:]),
            (503, Data(), [:]),
            (503, Data(), [:])
        ])
        let controller = makeController(transport: transport, tokens: FakeTokenStore(initial: stored), retryDelay: { _ in })

        await controller.uploadFile(at: tempURL, name: "clip.mp4")

        XCTAssertEqual(controller.upload, .failed("Не удалось загрузить файл"))
    }

    func testUploadCancelledPublishesFailedOtmeneno() async throws {
        let tempURL = try makeTempFile()
        defer { try? FileManager.default.removeItem(at: tempURL) }
        let stored = StoredTokens(access: "acc", refresh: "ref", expiryDate: Date().addingTimeInterval(3600), email: "me@example.com")
        let initHeaders = ["Location": "https://www.googleapis.com/upload/drive/v3/files?upload_id=xyz"]
        let transport = FakeTransport(responses: [
            (200, Data(), initHeaders),
            (503, Data(), [:])
        ])
        var task: Task<Void, Never>!
        let controller = makeController(transport: transport, tokens: FakeTokenStore(initial: stored), retryDelay: { _ in task.cancel() })

        task = Task { await controller.uploadFile(at: tempURL, name: "clip.mp4") }
        await task.value

        XCTAssertEqual(controller.upload, .failed("Отменено"))
    }

    func testUploadProactivelyRefreshesExpiredToken() async throws {
        let tempURL = try makeTempFile()
        defer { try? FileManager.default.removeItem(at: tempURL) }
        let stored = StoredTokens(access: "old-acc", refresh: "ref", expiryDate: Date().addingTimeInterval(-10), email: "me@example.com")
        let tokens = FakeTokenStore(initial: stored)
        let refreshJSON = Data("{\"access_token\":\"fresh-acc\",\"expires_in\":3600}".utf8)
        let initHeaders = ["Location": "https://www.googleapis.com/upload/drive/v3/files?upload_id=xyz"]
        let doneJSON = Data("{\"id\":\"file123\"}".utf8)
        let linkJSON = Data("{\"webViewLink\":\"https://drive.google.com/file123\"}".utf8)
        let transport = FakeTransport(responses: [
            (200, refreshJSON, [:]),
            (200, Data(), initHeaders),
            (200, doneJSON, [:]),
            (200, Data(), [:]),
            (200, linkJSON, [:])
        ])
        let controller = makeController(transport: transport, tokens: tokens)

        await controller.uploadFile(at: tempURL, name: "clip.mp4")

        XCTAssertEqual(controller.upload, .done(link: "https://drive.google.com/file123"))
        XCTAssertEqual(tokens.stored?.access, "fresh-acc")
    }

    // MARK: - connect() timeout / cancellation

    func testConnectCancellationDuringAuthorizationRestoresPriorConnectedState() async {
        let stored = StoredTokens(access: "a", refresh: "r", expiryDate: Date().addingTimeInterval(3600), email: "old@example.com")
        let tokens = FakeTokenStore(initial: stored)
        let controller = makeController(
            transport: FakeTransport(responses: []),
            tokens: tokens,
            authorizer: { _, _, _, _ in throw CancellationError() }
        )
        XCTAssertEqual(controller.connectionState, .connected(email: "old@example.com"))

        await controller.connect()

        XCTAssertEqual(controller.connectionState, .connected(email: "old@example.com"))
        XCTAssertEqual(controller.connectError, "Не дождались ответа от Google. Попробуйте ещё раз.")
    }

    func testConnectCancellationWithNoPriorSessionFallsBackToDisconnected() async {
        let controller = makeController(
            transport: FakeTransport(responses: []),
            tokens: FakeTokenStore(),
            authorizer: { _, _, _, _ in throw CancellationError() }
        )

        await controller.connect()

        XCTAssertEqual(controller.connectionState, .disconnected)
        XCTAssertEqual(controller.connectError, "Не дождались ответа от Google. Попробуйте ещё раз.")
    }

    // MARK: - Russian-wrapped Drive errors

    func testUploadDriveRejectionIsWrappedInRussianMessage() async throws {
        let tempURL = try makeTempFile()
        defer { try? FileManager.default.removeItem(at: tempURL) }
        let stored = StoredTokens(access: "acc", refresh: "ref", expiryDate: Date().addingTimeInterval(3600), email: "me@example.com")
        let initHeaders = ["Location": "https://www.googleapis.com/upload/drive/v3/files?upload_id=xyz"]
        let errorJSON = Data("{\"error\":{\"message\":\"forbidden\"}}".utf8)
        let transport = FakeTransport(responses: [
            (200, Data(), initHeaders),
            (403, errorJSON, [:])
        ])
        let controller = makeController(transport: transport, tokens: FakeTokenStore(initial: stored))

        await controller.uploadFile(at: tempURL, name: "clip.mp4")

        XCTAssertEqual(controller.upload, .failed("Google Диск отклонил загрузку (forbidden)"))
    }

    // MARK: - Keychain save handling

    func testConnectFailsWhenKeychainSaveFails() async {
        let tokenJSON = Data("{\"access_token\":\"acc\",\"refresh_token\":\"ref\",\"expires_in\":3600}".utf8)
        let aboutJSON = Data("{\"user\":{\"emailAddress\":\"me@example.com\"}}".utf8)
        let transport = FakeTransport(responses: [(200, tokenJSON, [:]), (200, aboutJSON, [:])])
        let tokens = FakeTokenStore()
        tokens.failSave = true
        let controller = makeController(transport: transport, tokens: tokens)

        await controller.connect()

        XCTAssertEqual(controller.connectionState, .disconnected)
        XCTAssertEqual(controller.connectError, "Не удалось сохранить доступ в Связке ключей.")
        XCTAssertNil(tokens.stored)
    }

    func testUploadSucceedsEvenWhenRefreshedTokenPersistFails() async throws {
        let tempURL = try makeTempFile()
        defer { try? FileManager.default.removeItem(at: tempURL) }
        let stored = StoredTokens(access: "old-acc", refresh: "ref", expiryDate: Date().addingTimeInterval(-10), email: "me@example.com")
        let tokens = FakeTokenStore(initial: stored)
        tokens.failSave = true
        let refreshJSON = Data("{\"access_token\":\"fresh-acc\",\"expires_in\":3600}".utf8)
        let initHeaders = ["Location": "https://www.googleapis.com/upload/drive/v3/files?upload_id=xyz"]
        let doneJSON = Data("{\"id\":\"file123\"}".utf8)
        let linkJSON = Data("{\"webViewLink\":\"https://drive.google.com/file123\"}".utf8)
        let transport = FakeTransport(responses: [
            (200, refreshJSON, [:]),
            (200, Data(), initHeaders),
            (200, doneJSON, [:]),
            (200, Data(), [:]),
            (200, linkJSON, [:])
        ])
        let controller = makeController(transport: transport, tokens: tokens)

        await controller.uploadFile(at: tempURL, name: "clip.mp4")

        // Upload still succeeds — the refreshed token is used in-memory even though
        // Keychain persistence failed (best-effort logged, not surfaced as a failure).
        XCTAssertEqual(controller.upload, .done(link: "https://drive.google.com/file123"))
        XCTAssertEqual(tokens.stored?.access, "old-acc")
    }

    // MARK: - post-upload calls (permission/webViewLink) re-auth on 401

    func testPermissionCallRefreshesOnceOn401ThenRetriesSucceeds() async throws {
        let tempURL = try makeTempFile()
        defer { try? FileManager.default.removeItem(at: tempURL) }
        let stored = StoredTokens(access: "acc", refresh: "ref", expiryDate: Date().addingTimeInterval(3600), email: "me@example.com")
        let tokens = FakeTokenStore(initial: stored)
        let initHeaders = ["Location": "https://www.googleapis.com/upload/drive/v3/files?upload_id=xyz"]
        let doneJSON = Data("{\"id\":\"file123\"}".utf8)
        let refreshJSON = Data("{\"access_token\":\"new-acc\",\"expires_in\":3600}".utf8)
        let linkJSON = Data("{\"webViewLink\":\"https://drive.google.com/file123\"}".utf8)
        let transport = FakeTransport(responses: [
            (200, Data(), initHeaders),
            (200, doneJSON, [:]),
            (401, Data(), [:]),      // permission call rejected (token expired mid-upload)
            (200, refreshJSON, [:]), // single reauth refresh
            (200, Data(), [:]),      // permission retry succeeds
            (200, linkJSON, [:])     // webViewLink
        ])
        let controller = makeController(transport: transport, tokens: tokens)

        await controller.uploadFile(at: tempURL, name: "clip.mp4")

        XCTAssertEqual(controller.upload, .done(link: "https://drive.google.com/file123"))
        XCTAssertEqual(tokens.stored?.access, "new-acc")
    }

    // MARK: - file read failure

    func testUploadFailsWithFileUnreadableWhenSourceFileMissing() async {
        let missingURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        let stored = StoredTokens(access: "acc", refresh: "ref", expiryDate: Date().addingTimeInterval(3600), email: "me@example.com")
        let controller = makeController(transport: FakeTransport(responses: []), tokens: FakeTokenStore(initial: stored))

        await controller.uploadFile(at: missingURL, name: "clip.mp4")

        XCTAssertEqual(controller.upload, .failed("Не удалось прочитать файл"))
    }
}
