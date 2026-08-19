# macOS Library Redesign + Settings/About Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the flat recordings list with a thumbnail card grid (rename, search, context menu), and add Settings (recordings folder, countdown) and About windows.

**Architecture:** Pure logic (entry building, rename, size formatting, search filtering, countdown policy, settings storage keys) lives in testable non-UI types; SwiftUI views stay thin. Thumbnails are generated off-main via `AVAssetImageGenerator` and cached as `thumbnail.jpg` inside each immutable `.qreataproj` package. Settings is an extensible tabbed `NSWindow` (tabs enum) so waves 2–3 can add «Лицензия»/«Аккаунты».

**Tech Stack:** Swift 6.3, SwiftPM (`apps/macos/QreataKit`), SwiftUI + AppKit window controllers, AVFoundation, XCTest.

**Spec:** `docs/superpowers/specs/2026-08-19-macos-library-redesign.md`

## Global Constraints

- All user-facing strings in Russian; code, identifiers, commits in English.
- Do not touch the recording pipeline (SessionHandleLive, recorders) except the explicitly listed RecorderViewModel directory change.
- Builds/tests: run in FOREGROUND with a large timeout (600000 ms). Never background builds. If a build times out, re-run it.
- Run tests from `apps/macos/QreataKit` with `swift test`.
- Follow existing doc-comment style (explanatory /// comments on public types).
- `project.json` schema changes must be additive-optional (old manifests must decode).

---

### Task 1: Manifest `displayName` + rename/read logic in RecordingsLibrary

**Files:**
- Modify: `Sources/EditModel/ProjectManifest.swift` (add `displayName: String?`)
- Modify: `Sources/QreataApp/RecordingsLibrary.swift`
- Test: `Tests/QreataAppTests/RecordingsLibraryTests.swift`

**Interfaces:**
- Produces: `ProjectManifest.displayName: String?`; `RecordingEntry.subtitle: String` (date · size), `RecordingEntry.title` now prefers `displayName`; `RecordingsLibrary.rename(_ projectURL: URL, to name: String) throws`; `RecordingsLibrary.formattedFileSize(_ bytes: Int64) -> String`; `RecordingEntry.fileSizeBytes: Int64?`, `RecordingEntry.dateText: String`.

- [ ] **Step 1: Write failing tests** in `RecordingsLibraryTests.swift` (append to the existing test class, reuse its temp-dir helpers if present):

```swift
func testEntryPrefersDisplayNameFromManifest() throws {
    let dir = try makeTempDirectory()
    let project = try makeProject(in: dir, named: "20260818-100000", duration: 12,
                                  displayName: "Демо фичи")
    let entries = RecordingsLibrary.allEntries(in: dir)
    XCTAssertEqual(entries.first?.title, "Демо фичи")
    XCTAssertEqual(entries.first?.url, project)
}

func testEntryFallsBackToDateTitleWithoutDisplayName() throws {
    let dir = try makeTempDirectory()
    _ = try makeProject(in: dir, named: "20260818-100000", duration: 12, displayName: nil)
    let entries = RecordingsLibrary.allEntries(in: dir)
    XCTAssertEqual(entries.first?.title, entries.first?.dateText)
}

func testRenameWritesDisplayNameIntoManifest() throws {
    let dir = try makeTempDirectory()
    let project = try makeProject(in: dir, named: "20260818-100000", duration: 12, displayName: nil)
    try RecordingsLibrary.rename(project, to: "  Новое имя  ")
    XCTAssertEqual(RecordingsLibrary.allEntries(in: dir).first?.title, "Новое имя")
}

func testRenameToBlankIsRejected() throws {
    let dir = try makeTempDirectory()
    let project = try makeProject(in: dir, named: "20260818-100000", duration: 12, displayName: nil)
    XCTAssertThrowsError(try RecordingsLibrary.rename(project, to: "   "))
}

func testEntryReportsPackageFileSize() throws {
    let dir = try makeTempDirectory()
    let project = try makeProject(in: dir, named: "20260818-100000", duration: 12, displayName: nil)
    try Data(repeating: 0, count: 2048)
        .write(to: project.appendingPathComponent("screen.mp4"))
    let entries = RecordingsLibrary.allEntries(in: dir)
    XCTAssertNotNil(entries.first?.fileSizeBytes)
    XCTAssertGreaterThanOrEqual(entries.first?.fileSizeBytes ?? 0, 2048)
}

func testFormattedFileSize() {
    XCTAssertEqual(RecordingsLibrary.formattedFileSize(0), "0 КБ")
    XCTAssertEqual(RecordingsLibrary.formattedFileSize(1_500_000), "1,5 МБ")
    XCTAssertEqual(RecordingsLibrary.formattedFileSize(2_400_000_000), "2,4 ГБ")
}
```

Add/extend a `makeProject(in:named:duration:displayName:)` helper that creates `<name>.qreataproj/` with a `project.json` encoding a `ProjectManifest.standard(...)` with the given `displayName`.

- [ ] **Step 2: Run tests, verify they fail** (`swift test --filter RecordingsLibraryTests`, foreground, timeout 600000). Expected: compile errors for missing `displayName`/`rename`/`fileSizeBytes`.

- [ ] **Step 3: Implement.**
  - `ProjectManifest`: add `public var displayName: String?` with doc comment («User-chosen recording name shown in the library; additive-optional»), add to `init` as `displayName: String? = nil` (last param before defaults is fine) — keep `standard(...)` unchanged.
  - `RecordingEntry`: add `public let dateText: String`, `public let fileSizeBytes: Int64?`, add `subtitle` computed (`"\(dateText) · \(RecordingsLibrary.formattedFileSize(size))"`, size omitted when nil).
  - `RecordingsLibrary.allEntries`: read manifest once per project (already reads for duration) — reuse a single decode returning `(duration, displayName)`; `title = displayName?.trimmed, non-empty ?? formattedTitle(for: date)`.
  - `fileSizeBytes`: sum of regular-file sizes directly inside the package (shallow enumerator with `.totalFileAllocatedSizeKey` fallback `.fileSizeKey`).
  - `rename`: trim whitespace; throw `CocoaError(.fileWriteInvalidFileName)` when empty; decode `project.json`, set `displayName`, encode back with `JSONEncoder` (`.prettyPrinted, .sortedKeys`), atomic write.
  - `formattedFileSize`: manual formatting with `ru_RU` decimal comma: `< 1 МБ` → КБ (rounded), `< 1 ГБ` → МБ one decimal, else ГБ one decimal. Use `String(format:)` and replace "." with "," (locale-stable for tests).

- [ ] **Step 4: Run the full suite** (`swift test`, foreground, timeout 600000). Expected: PASS.

- [ ] **Step 5: Commit** `feat(macos): recording rename via manifest displayName + size metadata`.

---

### Task 2: Thumbnail provider with on-disk cache

**Files:**
- Create: `Sources/QreataApp/RecordingThumbnails.swift`
- Test: `Tests/QreataAppTests/RecordingThumbnailsTests.swift`

**Interfaces:**
- Produces: `enum RecordingThumbnails` with `static func cacheURL(for projectURL: URL) -> URL` (`<pkg>/thumbnail.jpg`), `static func cachedImage(for projectURL: URL) -> CGImage?`, `static func generate(for projectURL: URL) async -> CGImage?` (loads cached, else extracts first readable frame of `screen.mp4` via `AVAssetImageGenerator`, writes JPEG cache, returns image; returns nil on unreadable media — caller shows placeholder).

- [ ] **Step 1: Write failing tests:**

```swift
func testCacheURLIsInsidePackage() {
    let url = URL(fileURLWithPath: "/tmp/a.qreataproj")
    XCTAssertEqual(RecordingThumbnails.cacheURL(for: url).lastPathComponent, "thumbnail.jpg")
    XCTAssertEqual(RecordingThumbnails.cacheURL(for: url).deletingLastPathComponent(), url)
}

func testCachedImageRoundTrip() throws {
    let dir = try makeTempDirectory()
    let pkg = dir.appendingPathComponent("a.qreataproj")
    try FileManager.default.createDirectory(at: pkg, withIntermediateDirectories: true)
    XCTAssertNil(RecordingThumbnails.cachedImage(for: pkg))
    try RecordingThumbnails.writeCache(makeSolidImage(width: 64, height: 40), for: pkg)
    let image = RecordingThumbnails.cachedImage(for: pkg)
    XCTAssertEqual(image?.width, 64)
}

func testGenerateReturnsNilForMissingMedia() async throws {
    let dir = try makeTempDirectory()
    let pkg = dir.appendingPathComponent("a.qreataproj")
    try FileManager.default.createDirectory(at: pkg, withIntermediateDirectories: true)
    let image = await RecordingThumbnails.generate(for: pkg)
    XCTAssertNil(image)
}
```

`makeSolidImage` — small CGContext-drawn CGImage helper in the test file. Expose `writeCache(_:for:)` internally (used by tests and by `generate`).

- [ ] **Step 2: Run, verify failure** (compile errors).

- [ ] **Step 3: Implement** `RecordingThumbnails`:
  - `generate`: return `cachedImage` if present; else `AVURLAsset(url: pkg/screen.mp4)`, `AVAssetImageGenerator` (`appliesPreferredTrackTransform = true`, `maximumSize = CGSize(width: 640, height: 640)`), request frame at 0.1s with wide tolerances; on success `writeCache` (JPEG 0.8 via `CGImageDestination`), return image. All failures → nil. No main-actor requirement.

- [ ] **Step 4: Run full suite.** PASS.

- [ ] **Step 5: Commit** `feat(macos): recording thumbnail generation with in-package cache`.

---

### Task 3: Library grid model — search filter + grid card presentation

**Files:**
- Create: `Sources/QreataApp/RecordingsLibraryModel.swift`
- Test: `Tests/QreataAppTests/RecordingsLibraryModelTests.swift`

**Interfaces:**
- Produces: `enum RecordingsLibraryModel` with `static func filtered(_ entries: [RecordingEntry], query: String) -> [RecordingEntry]` (case/diacritic-insensitive substring match on title and dateText; blank query → all).

- [ ] **Step 1: Failing tests:**

```swift
func testBlankQueryReturnsAll() { /* two entries, query "  " → both */ }
func testFilterMatchesTitleCaseInsensitively() { /* "Демо" matches query "демо" */ }
func testFilterMatchesDateText() { /* dateText "18 авг, 10:00" matches "18 авг" */ }
func testFilterExcludesNonMatches() { /* query "xyz" → [] */ }
```

Build entries with `RecordingEntry(url:title:duration:...)` directly.

- [ ] **Step 2: Run, verify failure.**
- [ ] **Step 3: Implement** with `range(of:options:[.caseInsensitive,.diacriticInsensitive], locale: Locale(identifier:"ru_RU"))`.
- [ ] **Step 4: Run full suite.** PASS.
- [ ] **Step 5: Commit** `feat(macos): library search filtering model`.

---

### Task 4: Library UI — card grid, rename, context menu, empty state

**Files:**
- Modify: `Sources/QreataApp/Views/Library/RecordingsLibraryView.swift` (rewrite)
- Create: `Sources/QreataApp/Views/Library/RecordingCardView.swift`
- Modify: `Sources/QreataApp/Views/Library/RecordingsLibraryWindowController.swift` (pass `onRecordNew` callback)
- Modify: `Sources/QreataApp/Views/Launcher/AppDelegate.swift` (wire `onRecordNew` to show launcher)

**Interfaces:**
- Consumes: Tasks 1–3 APIs (`RecordingEntry.subtitle`, `RecordingsLibrary.rename`, `RecordingThumbnails.generate`, `RecordingsLibraryModel.filtered`).
- Produces: `RecordingsLibraryView(directory:onOpen:onRecordNew:)`; `RecordingsLibraryWindowController(directory:editorWindowManager:onRecordNew:)`.

- [ ] **Step 1: Implement `RecordingCardView`** — no unit tests for pure SwiftUI (logic already tested); card:

```swift
/// One tile in the recordings grid: cached/async thumbnail, duration badge,
/// editable title, «date · size» subtitle. Pure presentation — every action
/// is a callback owned by `RecordingsLibraryView`.
struct RecordingCardView: View {
    let entry: RecordingEntry
    let onOpen: () -> Void
    let onRename: (String) -> Void
    let onRevealInFinder: () -> Void
    let onDelete: () -> Void

    @State private var thumbnail: CGImage?
    @State private var isRenaming = false
    @State private var draftTitle = ""
    // body: VStack { ZStack(thumbnail 16:10, RoundedRectangle Theme.Radius.card,
    //   placeholder Image(systemName: "video") on Theme.elevatedSurface;
    //   duration badge bottom-trailing: Capsule black 0.55 opacity, white 11pt monospacedDigit) 
    //   title: Text or TextField("Название", text: $draftTitle) when isRenaming,
    //     .onSubmit { onRename(draftTitle) }; double-tap on title starts rename
    //   subtitle: entry.subtitle, 11pt secondary }
    // .task(id: entry.url) { thumbnail = await RecordingThumbnails.generate(for: entry.url) }
    // .contextMenu { «Открыть в редакторе», «Переименовать», «Показать в Finder»,
    //                Divider, «Переместить в корзину» (role: .destructive) }
    // .onTapGesture(count: 2 on thumbnail area = onOpen); single click on thumbnail also onOpen
}
```

- [ ] **Step 2: Rewrite `RecordingsLibraryView`:**
  - Keep existing deletion confirmation dialog + error alert logic verbatim.
  - State: `entries`, `query: String`, `pendingDeletion`, `errorMessage`.
  - `ScrollView { LazyVGrid(columns: [GridItem(.adaptive(minimum: 224, maximum: 280), spacing: Theme.Spacing.md)], spacing: Theme.Spacing.md) }`, padding `Theme.Spacing.lg`, background `Theme.editorBackground`, `.preferredColorScheme(.dark)`.
  - Toolbar: `.searchable(text: $query, prompt: "Поиск")` — if `.searchable` misbehaves in a plain NSWindow, use a `TextField` styled in the header row instead (decide at build time; header-row TextField is the fallback of record).
  - Visible entries: `RecordingsLibraryModel.filtered(entries, query: query)`.
  - Rename handler: `try RecordingsLibrary.rename(entry.url, to: newName)` then `reload()`, errors into `errorMessage`.
  - Reveal: `NSWorkspace.shared.activateFileViewerSelecting([entry.url])`.
  - Empty state (no entries at all): icon `video.badge.plus` 40pt, «Записей пока нет», subtitle «Нажмите, чтобы записать первое видео», prominent button «Записать первое видео» → `onRecordNew()`. When search yields nothing but entries exist: centered «Ничего не нашлось».
- [ ] **Step 3: Wire controller + AppDelegate.** `RecordingsLibraryWindowController` gains `onRecordNew: () -> Void`; AppDelegate passes `{ [weak windowController] in windowController?.show() }` — note the launcher controller is created AFTER the library controller today; restructure creation order (create library controller last, or set a settable closure after both exist — use a settable `var onRecordNew`). Window minSize stays; title stays «Мои записи».
- [ ] **Step 4: Build + full tests** (`swift build && swift test`, foreground, 600000). Fix compile fallout.
- [ ] **Step 5: Commit** `feat(macos): recordings library card grid with thumbnails, rename, search`.

---

### Task 5: App settings storage + Settings window (tab «Общие»)

**Files:**
- Create: `Sources/QreataApp/AppSettings.swift`
- Create: `Sources/QreataApp/Views/Settings/SettingsWindowController.swift`
- Create: `Sources/QreataApp/Views/Settings/SettingsView.swift`
- Modify: `Sources/QreataApp/RecorderViewModel.swift` (`projectDirectory` becomes `public var`)
- Modify: `Sources/QreataApp/Views/Launcher/AppDelegate.swift` (apply saved dir on launch; live-update vm + library on change)
- Modify: `Sources/QreataApp/Views/Library/RecordingsLibraryWindowController.swift` (directory becomes provider closure `() -> URL`)
- Test: `Tests/QreataAppTests/AppSettingsTests.swift`

**Interfaces:**
- Produces:

```swift
/// Persisted app-wide preferences. Pure UserDefaults facade — injectable suite for tests.
public final class AppSettings {
    public init(defaults: UserDefaults = .standard)
    /// nil → RecorderViewModel.defaultProjectDirectory
    public var recordingsDirectory: URL? { get set }      // key "settings.recordingsDirectory" (bookmark-free path string)
    public var countdownSeconds: Int { get set }          // key "settings.countdownSeconds", allowed {0,3,5}, default 0, invalid → 0
    public var effectiveRecordingsDirectory: URL { get }  // override ?? default
}
enum SettingsTab: String, CaseIterable { case general /* wave2: license, wave3: accounts */ }
```

`SettingsWindowController.show(tab:)` — one reusable NSWindow, title «Настройки», hosts `SettingsView`.

- [ ] **Step 1: Failing tests** (`AppSettingsTests` with `UserDefaults(suiteName:)`): default nil directory → effective == defaultProjectDirectory; set/get roundtrip; countdown default 0; setting 4 → reads 0; setting 5 → 5.
- [ ] **Step 2: Run, verify failure.**
- [ ] **Step 3: Implement** `AppSettings`, `SettingsView` (TabView with one tab «Общие»: labeled row «Папка записей» — path text (`.middle` truncation) + «Изменить…» button opening `NSOpenPanel` (`canChooseDirectories = true, canChooseFiles = false`) + «Сбросить» when overridden; Picker «Отсчёт перед записью»: Выкл/3 сек/5 сек), `SettingsWindowController` (450×260, not resizable, `isReleasedWhenClosed = false`).
- [ ] **Step 4: Wire.** RecorderViewModel: `private let projectDirectory` → `public var projectDirectory` (doc comment updated: settings may repoint it between recordings; never during `.recording` — AppDelegate only sets it from the settings sheet, and startRecording reads it at start). AppDelegate: construct `AppSettings()`, pass `projectDirectory: settings.effectiveRecordingsDirectory` into vm init; SettingsView takes `onDirectoryChange: (URL?) -> Void` → AppDelegate updates `vm.projectDirectory` and library re-reads via provider. Library controller: `init(directoryProvider: @escaping () -> URL, ...)`, view built per-`show()` or reads provider on reload — simplest: store provider, `makeWindow` uses `directoryProvider()` each `show()` by rebuilding `contentView` root when directory changed; acceptable to rebuild content on every `show()`.
- [ ] **Step 5: Build + full tests.** PASS.
- [ ] **Step 6: Commit** `feat(macos): settings window with recordings folder and countdown prefs`.

---

### Task 6: Countdown before recording (launcher) + About window + status-item menu

**Files:**
- Create: `Sources/QreataApp/CountdownPolicy.swift`
- Create: `Sources/QreataApp/Views/Settings/AboutWindowController.swift`
- Modify: `Sources/QreataApp/Views/Launcher/TellaLauncherView.swift` (countdown overlay before start)
- Modify: `Sources/QreataApp/Views/Launcher/StatusItemController.swift` (context menu: «Мои записи», «Настройки…» ⌘,, «О программе Qreata», «Выход» ⌘Q)
- Modify: `Sources/QreataApp/Views/Launcher/AppDelegate.swift` (own Settings/About controllers, pass to status item)
- Test: `Tests/QreataAppTests/CountdownPolicyTests.swift`

**Interfaces:**
- Produces: `struct CountdownPolicy { static func ticks(forSeconds: Int) -> [Int] }` — `0 → []`, `3 → [3,2,1]`, `5 → [5,4,3,2,1]`, negative → `[]`.
- Consumes: `AppSettings.countdownSeconds` (Task 5).

- [ ] **Step 1: Failing tests** for `CountdownPolicy.ticks` (4 cases above).
- [ ] **Step 2: Run, verify failure.**
- [ ] **Step 3: Implement policy** (one-liner `guard > 0 else []; stride(from:through:by:)`).
- [ ] **Step 4: Launcher countdown.** In `TellaLauncherView`, the record-button action currently calls the start closure directly; wrap it: read `AppSettings().countdownSeconds`; if 0 — start immediately (unchanged path); else show full-preview overlay (dark 0.6 backdrop, huge white monospaced digit, «Отмена» button), advance digits with `Task.sleep(1s)`; cancel aborts without starting; after last tick call the original start closure. State lives in the view (`@State countdownRemaining: Int?`, `@State countdownTask: Task<Void, Never>?`). If a recording phase change arrives mid-countdown, cancel.
- [ ] **Step 5: About window.** `AboutWindowController` (320×360, non-resizable): app icon (`NSApp.applicationIconImage`), «Qreata», «Версия X (Y)» from `Bundle.main` (`CFBundleShortVersionString`/`CFBundleVersion`, fallback «dev»), text «Запись и монтаж экранных видео», Link «qreata.ru» → `https://qreata.ru`, «© 2026 Qreata».
- [ ] **Step 6: Status-item menu.** In `showContextMenu()` add items before «Выход»: «Мои записи» (library.show()), «Настройки…» (keyEquivalent ","), «О программе Qreata», separator. Controllers injected via init params (weak-capture closures fine). Keep left-click behavior untouched.
- [ ] **Step 7: Build + full tests.** PASS.
- [ ] **Step 8: Commit** `feat(macos): recording countdown, About window, richer status-item menu`.

---

### Task 7: Final verification + install

- [ ] **Step 1:** `swift test` full suite, foreground, 600000 timeout. All green.
- [ ] **Step 2:** Rebuild + install the app with the repo's script (`make-app.sh` — keep the «Qreata Dev» signing identity, NEVER ad-hoc), install to `/Applications/Qreata.app`.
- [ ] **Step 3:** Smoke via logs/screenshot where possible: library window opens with grid; settings and about open from status-item menu.
- [ ] **Step 4:** Commit any fixups `fix(macos): wave-1 integration fixups`.

## Self-Review

- Spec coverage: grid+thumbnails (T2/T4), duration badge/metadata (T1/T4), rename (T1/T4), context menu (T4), search (T3/T4), empty state CTA (T4), settings folder+countdown (T5/T6), extensible tabs (T5), About (T6), menu entries (T6), tests+full suite (each task) — covered.
- Placeholders: card view body is intentionally spec-by-comment for layout details; all logic APIs are exact. No TBDs.
- Types consistent across tasks (checked `rename`, `filtered`, `generate`, `AppSettings`).
