# macOS Google Drive Upload Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Connect a Google account (OAuth PKCE, loopback) in Settings «Аккаунты», upload the exported MP4 to Google Drive from the export sheet, get a share link copied to the clipboard.

**Architecture:** New pure SwiftPM target `CloudUpload` (no AppKit): PKCE, authorization URL, loopback-redirect parsing, token exchange/refresh, resumable-upload state machine — all behind an injectable `HTTPTransport` protocol. Live layer: URLSession transport, Network.framework loopback listener, Keychain token store. App layer: `GoogleDriveController` (@MainActor), Settings tab «Аккаунты», upload UI in the export sheet.

**Tech Stack:** Swift 6.3, Network.framework, URLSession, Security (Keychain), XCTest. No third-party deps.

**Spec:** `docs/superpowers/specs/2026-08-19-macos-google-drive.md`

## Global Constraints

- User-facing strings Russian; code/identifiers/commits English.
- No secrets in repo. Client ID is not a secret; it's read from Info.plist key `QreataGoogleClientID` with a Settings override (UserDefaults `settings.googleClientID`); empty → UI shows «Укажите Client ID в настройках» degradation.
- Scope: `https://www.googleapis.com/auth/drive.file` only.
- Chunks 8 MiB; resumable per Drive v3 (308 Resume Incomplete handling).
- FOREGROUND builds/tests, big timeout; full `swift test` per commit; TDD for all pure logic.
- Recording/editor pipelines untouched; export gating from wave 2.5 keeps working (upload button appears only on successful export).

---

### Task 1: `CloudUpload` pure module (PKCE, OAuth, resumable state machine)

**Files:**
- Modify: `Package.swift` (target CloudUpload + CloudUploadTests + product; add to QreataApp deps)
- Create: `Sources/CloudUpload/PKCE.swift`, `OAuthFlow.swift`, `TokenResponse.swift`, `ResumableUpload.swift`, `HTTPTransport.swift`
- Test: `Tests/CloudUploadTests/PKCETests.swift`, `OAuthFlowTests.swift`, `ResumableUploadTests.swift`

**Interfaces:**

```swift
public enum PKCE {
    /// 43–128 char URL-safe verifier from secure random bytes.
    public static func generateVerifier() -> String
    /// base64url(SHA256(verifier)), no padding.
    public static func challenge(for verifier: String) -> String
}
public struct OAuthConfig: Equatable {
    public var clientID: String
    public var redirectURI: String   // http://127.0.0.1:PORT
    public init(clientID: String, redirectURI: String)
}
public enum OAuthFlow {
    public static let scope = "https://www.googleapis.com/auth/drive.file"
    public static func authorizationURL(config: OAuthConfig, challenge: String, state: String) -> URL
    /// Parses "GET /?code=...&state=..." request line/URL; nil on error/param mismatch.
    public static func parseRedirect(requestLine: String, expectedState: String) -> String?
    public static func tokenRequest(config: OAuthConfig, code: String, verifier: String) -> URLRequest   // POST oauth2.googleapis.com/token
    public static func refreshRequest(config: OAuthConfig, refreshToken: String) -> URLRequest
}
public struct TokenResponse: Codable, Equatable {
    public var accessToken: String; public var refreshToken: String?; public var expiresIn: Int
    // custom CodingKeys snake_case
    public static func parse(_ data: Data) -> TokenResponse?
}
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest, body: Data?) async throws -> (Int, Data, [String: String]) // status, body, headers
}
/// Drive v3 resumable upload state machine over an injected transport.
public struct ResumableUpload {
    public static let chunkSize = 8 * 1024 * 1024
    public static func initRequest(accessToken: String, fileName: String, mimeType: String) -> URLRequest // POST upload/drive/v3/files?uploadType=resumable, name in JSON body
    public static func chunkRequest(sessionURL: URL, chunk: Data, offset: Int, total: Int) -> URLRequest  // PUT with Content-Range
    /// Interprets a chunk response: 308 → .continueFrom(nextOffset from Range header, or offset+chunk if absent), 200/201 → .done(fileID from JSON), 401 → .needsAuthRefresh, 5xx → .retrySameChunk, else .failed(message)
    public static func interpret(status: Int, headers: [String: String], body: Data, sentUpTo: Int) -> ChunkOutcome
}
public enum ChunkOutcome: Equatable { case continueFrom(Int), done(fileID: String), needsAuthRefresh, retrySameChunk, failed(String) }
```

- [ ] **Step 1: Failing tests.** PKCE: verifier length/charset, distinct per call; challenge matches a known RFC 7636 vector (verifier "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk" → challenge "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"). OAuthFlow: authorizationURL contains client_id/redirect_uri/scope/state/code_challenge(+method S256)/response_type=code/access_type=offline; parseRedirect extracts code, rejects wrong state, rejects error=access_denied; tokenRequest/refreshRequest bodies form-encoded with expected params. TokenResponse: snake_case parse. ResumableUpload: initRequest headers (Authorization, X-Upload-Content-Type), chunkRequest Content-Range `bytes 0-8388607/20000000` form; interpret: 308 with Range `bytes=0-8388607` → continueFrom(8388608); 308 without Range → continueFrom(sentUpTo); 200 with `{"id":"abc"}` → done("abc"); 401 → needsAuthRefresh; 503 → retrySameChunk; 403 body message → failed.
- [ ] **Step 2: verify failure. Step 3: implement. Step 4: full suite. Step 5: commit** `feat(macos): CloudUpload module — PKCE, OAuth flow, resumable upload core`.

---

### Task 2: Live layer — loopback listener, Keychain store, URLSession transport, GoogleDriveController

**Files:**
- Create: `Sources/QreataApp/GoogleDrive/LoopbackServer.swift` (NWListener on 127.0.0.1 random port; accepts one connection, reads the request head, replies 200 text/html «Готово! Вернитесь в Qreata.» and hands the request line to a continuation; `start() async throws -> (port: UInt16)`, `awaitRedirect() async -> String`, `stop()`)
- Create: `Sources/QreataApp/GoogleDrive/KeychainTokenStore.swift` (service `ru.qreata.google-drive`: save/load/delete `StoredTokens {access, refresh, expiryDate, email}` as JSON in one generic-password item)
- Create: `Sources/QreataApp/GoogleDrive/URLSessionTransport.swift` (HTTPTransport conformance)
- Create: `Sources/QreataApp/GoogleDrive/GoogleDriveController.swift`
- Test: `Tests/QreataAppTests/GoogleDriveControllerTests.swift` (mock transport; no network, no real Keychain — inject a `TokenStoring` protocol with an in-memory fake)

**Interfaces:**

```swift
public protocol TokenStoring { func save(_ t: StoredTokens) throws; func load() -> StoredTokens?; func delete() }
@MainActor public final class GoogleDriveController: ObservableObject {
    @Published public private(set) var connectionState: ConnectionState  // .disconnected | .connecting | .connected(email: String) | .missingClientID
    @Published public private(set) var upload: UploadProgress?           // .running(fraction) | .done(link: String) | .failed(message)
    public init(clientIDProvider: @escaping () -> String?, transport: HTTPTransport, tokens: TokenStoring, openURL: @escaping (URL) -> Void)
    public func connect() async    // full PKCE dance via LoopbackServer (live) — in tests the loopback is bypassed via an injectable authorizer closure
    public func disconnect()
    public func uploadFile(at url: URL, name: String) async // init session → chunks loop → set anyone-reader permission → fetch webViewLink → clipboard handled by caller via published state
}
```

Controller behaviors (tested with mock transport): missingClientID when provider nil/empty; refresh-on-401 mid-upload then resume same chunk; upload success publishes .done(link); permission POST (`/drive/v3/files/{id}/permissions` role=reader type=anyone) then `files/{id}?fields=webViewLink`; email from `drive/v3/about?fields=user` on connect; disconnect deletes tokens → .disconnected.

- [ ] Steps: TDD controller with fakes; loopback + keychain + transport live pieces (no unit tests — thin, doc-commented); full suite; commit `feat(macos): Google Drive controller, loopback OAuth, keychain tokens`.

---

### Task 3: UI — Settings «Аккаунты», export-sheet upload, docs, final verify

**Files:**
- Modify: `Sources/QreataApp/AppSettings.swift` (`SettingsTab.accounts`; `googleClientID: String?` UserDefaults override, key `settings.googleClientID`)
- Modify: `Sources/QreataApp/Views/Settings/SettingsView.swift` (tab «Аккаунты»: state rows — «Подключено как …» / «Не подключено» / «Укажите Client ID в настройках» with a Client ID field; buttons «Подключить Google Диск» / «Отключить» with confirm)
- Modify: `Sources/QreataApp/Views/ExportSheetView.swift` (on export success: button «Загрузить на Google Диск» (disabled+hint when not connected → «Открыть настройки»), progress bar with «Отмена», on done: «Ссылка скопирована» + NSPasteboard copy of webViewLink; errors Russian with «Повторить»)
- Modify: `Sources/QreataApp/Views/Launcher/AppDelegate.swift` + `MainWindowView.swift` (own GoogleDriveController, thread into settings sheet + editor/export)
- Create: `docs/macos-google-drive-setup.md` (Russian: Google Cloud Console project → OAuth consent screen (External, scope drive.file) → Desktop client ID → put into Info.plist QreataGoogleClientID or Settings field)
- Modify: `apps/macos/QreataKit/scripts/make-app.sh` (Info.plist key `QreataGoogleClientID` empty placeholder)
- Test: extend `Tests/QreataAppTests/AppSettingsTests.swift` (googleClientID roundtrip/nil)

- [ ] Steps: implement; full suite; make-app.sh rebuild + install + launch check; commit `feat(macos): Google Drive upload from export sheet + accounts settings`.

## Self-Review

- Spec coverage: pure module (T1 = spec §1), loopback (T2 §2), OAuth+client ID config (T1/T3 §3), Keychain (T2 §4), accounts tab (T3 §5), export upload+link+clipboard (T3 §6), resumable 8MB+308 (T1 §7), docs (T3 §8), no third-party deps (all), degradation without client ID (T2/T3). Tests per module.
- Types consistent (HTTPTransport/TokenStoring/ChunkOutcome across T1–T3).
