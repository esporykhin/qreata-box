# macOS Licensing (one-time payment) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 7-day trial, offline Ed25519-signed license keys, activation UI, «Лицензия» settings tab, gating of record/export, and a `qreata-license` CLI for issuing keys.

**Architecture:** New pure SwiftPM target `Licensing` (CryptoKit only, no UI): key codec + signature verification + trial math + state machine, persistence behind injectable FileManager/clock. App layer: `LicenseController` (loads state, exposes it to UI), activation window, settings tab, launcher trial pill, UI-level gating (recording start button and export sheet); the recording pipeline itself is untouched. CLI target signs payloads with a private key kept OUTSIDE the repo.

**Tech Stack:** Swift 6.3, CryptoKit (Curve25519.Signing), SwiftPM, XCTest.

**Spec:** `docs/superpowers/specs/2026-08-19-macos-licensing.md`

## Global Constraints

- User-facing strings Russian; code/identifiers/commits English.
- Private keys NEVER in the repository or in test fixtures committed with real production keys; tests generate throwaway keypairs at runtime.
- Recording pipeline untouched; gating happens at UI action level only.
- Builds/tests FOREGROUND, big timeout, re-run on timeout; full `swift test` before each commit.
- Editing existing recordings is never blocked — only NEW recording start and export.
- Key format: `base64url(payloadJSON) + "." + base64url(signature)`; payload `{"v":1,"product":"qreata-macos","email":"...","issuedAt":"ISO8601"}`.

---

### Task 1: `Licensing` target — key codec, verification, trial math, state

**Files:**
- Modify: `Package.swift` (add `.target(name: "Licensing")`, `.testTarget(name: "LicensingTests", dependencies: ["Licensing"])`, library product `Licensing`; add `"Licensing"` to QreataApp deps)
- Create: `Sources/Licensing/LicenseKey.swift`
- Create: `Sources/Licensing/LicenseState.swift`
- Test: `Tests/LicensingTests/LicenseKeyTests.swift`, `Tests/LicensingTests/LicenseStateTests.swift`

**Interfaces:**
- Produces:

```swift
public struct LicensePayload: Codable, Equatable {
    public var v: Int
    public var product: String
    public var email: String
    public var issuedAt: String
    public init(v: Int = 1, product: String = "qreata-macos", email: String, issuedAt: String)
}
public enum LicenseKey {
    public static func encode(_ payload: LicensePayload, privateKey: Curve25519.Signing.PrivateKey) throws -> String
    /// Parses and verifies; throws LicenseError on any failure.
    public static func verify(_ key: String, publicKey: Curve25519.Signing.PublicKey) throws -> LicensePayload
}
public enum LicenseError: Error, Equatable { case malformed, badSignature, wrongProduct, unsupportedVersion }
public enum LicenseState: Equatable {
    case trial(daysLeft: Int)
    case expired
    case licensed(email: String)
}
public enum TrialMath {
    public static let trialDays = 7
    /// firstLaunch/lastSeen are persisted; `now` injected. Clock rollback (now < lastSeen)
    /// counts as if now == lastSeen. Returns .trial(daysLeft: 7...1) or .expired.
    public static func state(firstLaunch: Date, lastSeen: Date, now: Date) -> LicenseState
}
```

- [ ] **Step 1: Failing tests.** `LicenseKeyTests`: round-trip encode→verify returns payload; tampered payload (flip one base64url char) → `.badSignature` or `.malformed`; key signed by a different private key → `.badSignature`; `product: "other"` → `.wrongProduct`; `v: 2` → `.unsupportedVersion`; garbage string («не ключ») → `.malformed`; missing "." separator → `.malformed`. Generate throwaway `Curve25519.Signing.PrivateKey()` per test.
  `LicenseStateTests`: day 0 → `.trial(daysLeft: 7)`; day 6.9 → `.trial(daysLeft: 1)`; day 7.0 → `.expired`; clock rolled back 3 days behind lastSeen → daysLeft computed from lastSeen, not now.
- [ ] **Step 2: Run `swift test --filter LicensingTests`, verify failure** (module missing → compile error after Package.swift edit + stub absence).
- [ ] **Step 3: Implement.** base64url = base64 with `+/`→`-_`, strip `=`; decode re-pads. `verify`: split on first "."; decode both; `publicKey.isValidSignature(sig, for: payloadData)`; then product/version checks. `TrialMath.state`: `effectiveNow = max(now, lastSeen)`; `elapsedDays = effectiveNow - firstLaunch` in seconds / 86400; `daysLeft = trialDays - floor(elapsedDays)`; `daysLeft <= 0 → .expired`.
- [ ] **Step 4: Full `swift test`.** PASS.
- [ ] **Step 5: Commit** `feat(macos): Licensing module with Ed25519 keys and trial math`.

---

### Task 2: Persistence + `LicenseStore` (activation file, trial marker)

**Files:**
- Create: `Sources/Licensing/LicenseStore.swift`
- Test: `Tests/LicensingTests/LicenseStoreTests.swift`

**Interfaces:**
- Produces:

```swift
/// Owns license.json (activation) and trial.json (trial anchor) inside a directory
/// (production: Application Support/Qreata; tests: temp dir). Pure file I/O + Licensing
/// types; no UI, no singletons.
public final class LicenseStore {
    public init(directory: URL, publicKey: Curve25519.Signing.PublicKey, now: @escaping () -> Date = Date.init)
    /// Reads current state: licensed if license.json holds a key that verifies;
    /// otherwise trial/expired from trial.json (creating it on first call).
    /// Also bumps lastSeen (rollback guard) on every call.
    public func currentState() -> LicenseState
    /// Verifies and persists the key. Throws LicenseError.
    public func activate(key: String) throws -> LicensePayload
    /// Removes license.json (deactivation).
    public func deactivate() throws
    /// The stored raw key, masked for UI (first 8 + "…" + last 4), nil if none.
    public func maskedStoredKey() -> String?
}
```

- [ ] **Step 1: Failing tests** (temp dir + fixed `now` closures): first `currentState()` creates trial.json and returns `.trial(daysLeft: 7)`; advancing injected now 8 days → `.expired`; `activate` with valid generated key → `.licensed(email:)` and survives a new LicenseStore instance (restart); `activate` with bad key throws and state unchanged; `deactivate` returns to trial state; corrupt license.json (garbage bytes) → falls back to trial, not crash; clock rollback: now jumps back → state no better than before (lastSeen guard); `maskedStoredKey` masks correctly.
- [ ] **Step 2: Verify failure.**
- [ ] **Step 3: Implement.** trial.json = `{"firstLaunch": ISO8601, "lastSeen": ISO8601}` (Codable struct, atomic writes). license.json = `{"key": "..."}`. `currentState`: license.json → `LicenseKey.verify` (failure = ignore file, fall through to trial); trial flow per TrialMath.
- [ ] **Step 4: Full suite.** PASS.
- [ ] **Step 5: Commit** `feat(macos): license store with trial anchor and offline activation`.

---

### Task 3: `qreata-license` CLI

**Files:**
- Modify: `Package.swift` (add `.executableTarget(name: "qreata-license", dependencies: ["Licensing"])`)
- Create: `Sources/qreata-license/main.swift`
- Test: `Tests/LicensingTests/LicenseCLICoreTests.swift`
- Create: `Sources/Licensing/LicenseCLICore.swift`

**Interfaces:**
- Produces (logic in library so it's testable; main.swift is a thin argv shim):

```swift
public enum LicenseCLICore {
    /// Returns (privateKeyBase64, publicKeyBase64) raw-representation base64.
    public static func generateKeypair() -> (privateKey: String, publicKey: String)
    public static func issue(email: String, privateKeyBase64: String, now: Date) throws -> String
    public static func verify(key: String, publicKeyBase64: String) throws -> LicensePayload
}
```

main.swift subcommands: `generate-keypair [--out-dir PATH]` (writes `qreata-private.key`/`qreata-public.key`, prints paths), `issue --email E --private-key-file PATH` (prints key), `verify --key K --public-key-file PATH` (prints payload or error, exit 1).

- [ ] **Step 1: Failing tests** for LicenseCLICore: keypair strings decode to working keys (issue→verify round-trip); `issue` produces key whose payload email/product match; `verify` with wrong public key throws.
- [ ] **Step 2: Verify failure.**
- [ ] **Step 3: Implement core + main.swift shim** (FileHandle/CommandLine parsing, no ArgumentParser dependency).
- [ ] **Step 4: Full suite + `swift run qreata-license generate-keypair --out-dir /tmp/qlk-test && swift run qreata-license issue --email test@qreata.ru --private-key-file /tmp/qlk-test/qreata-private.key`** — verify printed key verifies. PASS.
- [ ] **Step 5: Commit** `feat(macos): qreata-license CLI for issuing offline keys`.

---

### Task 4: Production keypair + embedded public key + docs

**Files:**
- Create: `Sources/Licensing/ProductionPublicKey.swift`
- Create: `docs/macos-licensing.md`

- [ ] **Step 1:** Run `swift run qreata-license generate-keypair --out-dir ~/Qreata-keys` (create dir, chmod 700; files chmod 600). NEVER copy the private key anywhere inside the repo.
- [ ] **Step 2:** `ProductionPublicKey.swift`: `public enum ProductionLicense { public static let publicKeyBase64 = "<generated>" ; public static var publicKey: Curve25519.Signing.PublicKey { get } }` (force-try decode with doc comment: value is a public key, not a secret).
- [ ] **Step 3:** `docs/macos-licensing.md` (Russian): формат ключа, где лежит приватный ключ (`~/Qreata-keys/qreata-private.key`, только на Маке Евгения), как выдать ключ после оплаты (`swift run qreata-license issue --email ...`), как проверить, как деактивировать у клиента, что делать при утере приватного ключа (перевыпуск пары + новый билд).
- [ ] **Step 4:** Sanity: `swift run qreata-license issue` with the production private key → app-side `LicenseKey.verify` against `ProductionLicense.publicKey` passes (add ONE test that verifies the embedded constant parses into a valid public key — not a signing test, no private key in repo).
- [ ] **Step 5: Commit** `feat(macos): embed production license public key + issuing docs`.

---

### Task 5: App integration — activation window, settings tab, launcher pill, gating

**Files:**
- Create: `Sources/QreataApp/LicenseController.swift`
- Create: `Sources/QreataApp/Views/Settings/LicenseActivationView.swift`
- Create: `Sources/QreataApp/Views/Settings/LicenseWindowController.swift`
- Modify: `Sources/QreataApp/AppSettings.swift` (extend `SettingsTab` with `.license`)
- Modify: `Sources/QreataApp/Views/Settings/SettingsView.swift` (tab «Лицензия»)
- Modify: `Sources/QreataApp/Views/Launcher/TellaLauncherView.swift` (trial pill + gate record button)
- Modify: `Sources/QreataApp/Views/ExportSheetView.swift` (gate export start)
- Modify: `Sources/QreataApp/Views/Launcher/AppDelegate.swift` (construct LicenseController, wire windows)
- Modify: `Sources/QreataApp/Views/Library/RecordingsLibraryWindowController.swift` + `AppDelegate.swift` (FIX parked wave-1 finding: refresh-on-folder-change must NOT steal focus — add `refreshIfVisible()` that rebuilds content without `NSApp.activate`/`makeKeyAndOrderFront`; `onDirectoryChange` calls it instead of `show()`)
- Test: `Tests/QreataAppTests/LicenseControllerTests.swift`

**Interfaces:**
- Consumes: `LicenseStore`, `LicenseState`, `ProductionLicense.publicKey`.
- Produces:

```swift
/// App-facing license facade: one instance in AppDelegate, MainActor-observable.
@MainActor public final class LicenseController: ObservableObject {
    @Published public private(set) var state: LicenseState
    public init(store: LicenseStore)          // production convenience: init() with App Support dir
    public func refresh()                      // re-reads store
    public func activate(key: String) -> String? // nil on success, Russian error message on failure
    public func deactivate()
    /// True when new recordings/exports are allowed (trial or licensed).
    public var isActionAllowed: Bool { get }
    /// «Триал: N дн.» / nil when licensed; «Триал истёк» when expired.
    public var trialBadgeText: String? { get }
}
```

- [ ] **Step 1: Failing tests** for LicenseController (temp-dir store): initial trial state; `isActionAllowed` true in trial, false when expired (inject old firstLaunch); activate with generated key flips to licensed and `trialBadgeText == nil`; activate with bad key returns Russian error and state unchanged; deactivate returns to trial; badge texts exact: trial → `"Триал: 7 дн."`, expired → `"Триал истёк"`.
- [ ] **Step 2: Verify failure.**
- [ ] **Step 3: Implement LicenseController** (error mapping: malformed → «Ключ не распознан. Проверьте, что скопировали его целиком.», badSignature → «Подпись ключа неверна.», wrongProduct/unsupportedVersion → «Этот ключ не подходит для данной версии Qreata.»).
- [ ] **Step 4: Activation window** (`LicenseWindowController`, 420×320): status line (trial days / expired / licensed email), большое поле ключа (TextEditor 3 lines), buttons «Активировать» (calls activate, shows error inline red) and «Купить Qreata» (opens `https://qreata.ru/buy` via NSWorkspace), после успеха — зелёная плашка «Лицензия активна: email» и кнопка «Готово».
- [ ] **Step 5: Settings tab «Лицензия»**: current status, masked key (`store.maskedStoredKey`), email, «Деактивировать» (with confirmationDialog), «Ввести ключ…» opens activation window. Extend `SettingsTab` with `case license`.
- [ ] **Step 6: Launcher pill + gating.** In TellaLauncherView: if `license.trialBadgeText != nil`, show a slim capsule above bottom dock: text + tap opens activation window. Record button: if `!license.isActionAllowed`, pressing it opens the activation window instead of `beginRecordingWithCountdown()`. LicenseController injected via environmentObject from LauncherWindowController/AppDelegate (follow how viewModel is currently passed — read first).
- [ ] **Step 7: Export gating.** In ExportSheetView entry point: if not allowed → replace export UI with message «Триал истёк. Активируйте лицензию, чтобы экспортировать.» + button «Активировать…» (opens activation window via callback wired from the editor's window manager or AppDelegate closure — read the export sheet's construction to find the cleanest injection point; a plain `let onLicenseRequired: (() -> Void)?` + `let isExportAllowed: Bool` pair of parameters is the fallback of record).
- [ ] **Step 8: Fix parked wave-1 finding** (refreshIfVisible, no focus steal — see Files list).
- [ ] **Step 9: Build + full suite.** PASS.
- [ ] **Step 10: Commit** `feat(macos): license activation UI, trial badge, record/export gating`.

---

### Task 6: Final verification + install

- [ ] **Step 1:** Full `swift test` foreground. All green.
- [ ] **Step 2:** `scripts/make-app.sh` rebuild + install /Applications/Qreata.app («Qreata Dev» identity, never ad-hoc). Launch, check log clean.
- [ ] **Step 3:** E2E check via CLI: issue a key with the PRODUCTION private key (~/Qreata-keys), verify it against embedded public key using `swift run qreata-license verify --public-key-file` with a temp file holding the embedded base64 — proves the pair matches.
- [ ] **Step 4:** Commit fixups if any: `fix(macos): wave-2 integration fixups`.

## Self-Review

- Spec coverage: target Licensing (T1), trial 7 дней + rollback guard (T1/T2), гейтинг записи/экспорта (T5), окно активации (T5), вкладка «Лицензия» (T5), плашка в лончере (T5), CLI (T3), прод-ключи вне репо + docs (T4), приёмка-тесты (T1/T2/T5), полный suite (каждая задача). Плюс парковка волны 1 (T5 step 8).
- Types consistent: LicenseState/LicensePayload/LicenseStore/LicenseController checked across tasks.
- No placeholders: exact strings, exact error mapping, exact file formats given.
