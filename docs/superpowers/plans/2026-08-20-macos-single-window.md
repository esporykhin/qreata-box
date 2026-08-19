# macOS Single Main Window + App Icon + Polish Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** One main window (Библиотека ↔ Запись ↔ Редактор) with sheets for Settings/About/License, license gating + trial badge, Dock app with a real icon, and smooth animated UX.

**Architecture:** `MainWindowController` owns the single NSWindow; `MainWindowModel` (pure, tested) owns navigation + teardown rules; screens are embedded SwiftUI views reusing wave-1 library content, the launcher's record content, and `EditorWindowView`. `LicenseController` wraps wave-2 `LicenseStore`. Multi-window controllers (launcher panel, library window, editor windows, settings/about windows) are deleted with their dead tests.

**Tech Stack:** Swift 6.3, SwiftUI + AppKit (NSWindow/NSHostingView), CryptoKit (via Licensing), iconutil/CoreGraphics for the icon.

**Spec:** `docs/superpowers/specs/2026-08-20-macos-single-window.md` (also carries forward `2026-08-19-macos-licensing.md` §UI)

## Global Constraints

- User-facing strings Russian; code/identifiers/commits English.
- Recording pipeline, CameraPreviewWindowController (bubble/HUD), SessionHandleLive: UNTOUCHED. Only their existing closure hooks may be rewired.
- Builds/tests FOREGROUND, big timeout, re-run on timeout; full `swift test` before each commit.
- Editing existing recordings is never license-blocked; only NEW recording start and export.
- Known teardown facts (from architecture recon): PlayerController stops only in deinit; `EditorWindowView.onDisappear` saves; LauncherView owns SelfPreviewController as @StateObject and releases camera via onDisappear + `viewModel.cameraPreviewEnabled = false`; LauncherWindowController's phase sink hides the panel on `.recording`. The single window must reproduce these behaviors explicitly.

---

### Task 1: MainWindowModel (pure) + MainWindowController shell + AppDelegate rewire

**Files:**
- Create: `Sources/QreataApp/MainWindowModel.swift`
- Create: `Sources/QreataApp/Views/Main/MainWindowController.swift`
- Create: `Sources/QreataApp/Views/Main/MainWindowView.swift`
- Create: `Sources/QreataApp/Views/Main/MainTopBar.swift`
- Modify: `Sources/QreataApp/Views/Launcher/AppDelegate.swift`
- Modify: `Sources/QreataApp/Views/Launcher/StatusItemController.swift`
- Test: `Tests/QreataAppTests/MainWindowModelTests.swift`

**Interfaces:**

```swift
public enum MainScreen: Equatable {
    case library
    case record
    case editor(URL)
}
/// Pure navigation policy for the single main window.
@MainActor public final class MainWindowModel: ObservableObject {
    @Published public private(set) var screen: MainScreen = .library
    /// Called just before leaving .editor — save/stop hooks registered by the editor screen.
    public var editorTeardown: (() -> Void)?
    /// Called just before leaving .record — releases the self-preview camera.
    public var recordTeardown: (() -> Void)?
    public func go(to screen: MainScreen)   // runs the relevant teardown when leaving editor/record
    public init()
}
```

`MainWindowController`: `init(model:content:)`-style — owns NSWindow (min 1000×640, `.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView`, `titlebarAppearsTransparent = true`, `titleVisibility = .hidden`, dark `Theme.editorBackground` NSColor backing), frame autosave name `"mainWindow"`, `isReleasedWhenClosed = false`, `show()`, `hide()`, `isWindowVisible`. Hosts `MainWindowView`.

`MainWindowView`: `MainTopBar` (left: «Qreata» wordmark 15pt semibold / in editor: «← Библиотека» button + project title; right: placeholder slot for trial pill (Task 5) + «Записать» button switching `.record`) over a screen container `ZStack` switching on `model.screen` with `.transition(.opacity.combined(with: .scale(scale: 0.98)))` and `withAnimation(.easeInOut(duration: 0.22))`. For Task 1 the three screens are placeholder Texts; real content lands in Tasks 2–4.

AppDelegate: construct `MainWindowModel` + `MainWindowController` after vm; `mainWindowController.show()` becomes the primary launch surface (replaces `libraryController.show()`; library/launcher/settings/about window controllers stay alive but unused paths keep compiling until Tasks 2–5 remove them). StatusItemController: left click → `mainWindowController.show()` when not recording (recording branch unchanged); menu closures unchanged for now.

- [ ] **Step 1: Failing tests** `MainWindowModelTests`: initial screen `.library`; `go(to:)` switches; leaving `.editor` runs `editorTeardown` exactly once (and not when entering); leaving `.record` runs `recordTeardown`; going to the same screen does not run teardown; teardown for editor also runs when jumping editor→record directly.
- [ ] **Step 2: verify failure. Step 3: implement model. Step 4: shell views + controller + rewire. Step 5: full `swift test` (fix fallout from primary-surface swap). Step 6: commit** `feat(macos): single main window shell with animated screen navigation`.

---

### Task 2: Library screen embedded

**Files:**
- Create: `Sources/QreataApp/Views/Main/LibraryScreenView.swift` (content extracted from `RecordingsLibraryView`: header «Мои записи» + search field + grid + empty state; no navigationTitle/toolbar)
- Modify: `Sources/QreataApp/Views/Library/RecordingsLibraryView.swift` → becomes a thin deprecated wrapper or is deleted along with `RecordingsLibraryWindowController` (delete both; AppDelegate drops libraryController; status-item «Мои записи» → `mainWindow.show(); model.go(to: .library)`)
- Modify: `Sources/QreataApp/Views/Main/MainWindowView.swift` (real library screen)
- Modify: `Sources/QreataApp/Views/Launcher/AppDelegate.swift`

**Interfaces:** `LibraryScreenView(directoryProvider: @escaping () -> URL, onOpen: (URL) -> Void, onRecordNew: () -> Void)` — reloads entries on `.onAppear` AND via a `refreshToken: Int` binding bumped by AppDelegate's `onDirectoryChange` (no focus stealing — fixes the wave-1 parked finding by construction; window is never re-shown, state just reloads).

- [ ] Steps: implement, wire `onOpen: { model.go(to: .editor($0)) }`, `onRecordNew: { model.go(to: .record) }`; delete dead controller + update/delete its tests; full suite; commit `feat(macos): library embedded in main window`.

---

### Task 3: Record screen embedded, floating launcher retired

**Files:**
- Create: `Sources/QreataApp/Views/Main/RecordScreenView.swift` — hosts the existing `LauncherView` content pattern: own `@StateObject SelfPreviewController` + `OnboardingViewModel`, onboarding branch, `TellaLauncherView` (reused as-is, `onClose` → `model.go(to: .library)`, `onShowLibrary` → same) centered in a fixed 360×430 card on the screen background (keeps `LauncherWindowLayout` sizes valid).
- Modify: `Sources/QreataApp/Views/Main/MainWindowView.swift`
- Modify: `Sources/QreataApp/Views/Launcher/AppDelegate.swift` — recording flow: subscribe once to `vm.$phase`: on `.recording` → `mainWindowController.hide()`; `vm.openEditorAfterStop = { url in mainWindowController.show(); model.go(to: .editor(url)) }`. Register `model.recordTeardown` from RecordScreenView (`selfPreview` stop + `vm.cameraPreviewEnabled = false`).
- Delete: `Sources/QreataApp/Views/Launcher/LauncherWindowController.swift`, `LauncherWindowPlacement.swift` (+ its tests), launcher-panel-specific code in StatusItemController (`windowController` param → main window closures).
- Modify: `Sources/QreataApp/Views/Launcher/LauncherView.swift` — keep (reused by RecordScreenView) or fold its body into RecordScreenView; implementer's choice, report it.

**Ruling carried:** `LauncherWindowPlacementTests` (10 tests) and any panel-geometry tests die with the panel. `LauncherWindowLayoutTests` stay (sizes still used by the embedded card).

- [ ] Steps: implement; verify record start hides main window and bubble appears (existing hooks), stop returns to editor screen; full suite (expect test deletions); commit `feat(macos): record screen in main window, floating launcher removed`.

---

### Task 4: Editor screen embedded, per-project windows retired

**Files:**
- Create: `Sources/QreataApp/Views/Main/EditorScreenView.swift` — port of `EditorWindowLoaderView` (async load via ProjectStore/ScreenPlaybackAssetBuilder → EditorViewModel + PlayerController → `EditorWindowView(viewModel:player:)`), plus explicit teardown: registers `model.editorTeardown = { try? viewModel.saveIfNeeded(); player.stop-or-pause + release }` — read PlayerController for the correct stop API (deinit is current stop point; add a public `func shutdown()` to PlayerController if none exists, doc-commented).
- Modify: `Sources/QreataApp/Views/Main/MainWindowView.swift` (top bar shows «← Библиотека» + entry title on `.editor`)
- Delete: `Sources/QreataApp/Views/EditorWindowManager.swift`, `EditorWindowGeometry.swift` + `EditorWindowGeometryTests.swift` (geometry now owned by main window). Keep `EditorWindowView` untouched.
- Modify: `Sources/QreataApp/Views/Launcher/AppDelegate.swift` (drop editorWindowManager)

- [ ] Steps: implement; back button runs teardown via `model.go(to: .library)`; full suite; commit `feat(macos): editor embedded in main window with explicit teardown`.

---

### Task 5: LicenseController + sheets (Settings/About/License) + gating + trial pill

**Files:**
- Create: `Sources/QreataApp/LicenseController.swift` (interface exactly as wave-2 plan Task 5: `@Published state`, `refresh()`, `activate(key:) -> String?` with Russian error mapping (malformed → «Ключ не распознан. Проверьте, что скопировали его целиком.», badSignature → «Подпись ключа неверна.», wrongProduct/unsupportedVersion → «Этот ключ не подходит для данной версии Qreata.»), `deactivate()`, `isActionAllowed`, `trialBadgeText` («Триал: N дн.» / «Триал истёк»); production convenience `init()` uses Application Support/Qreata + `ProductionLicense.publicKey`)
- Create: `Sources/QreataApp/Views/Main/LicenseSheetView.swift` (status line, TextEditor key field, «Активировать» + inline red error, «Купить Qreata» → NSWorkspace open `https://qreata.ru/buy`, success state «Лицензия активна: email» + «Готово»)
- Modify: `Sources/QreataApp/Views/Settings/SettingsView.swift` (+ tab «Лицензия»: статус, маскированный ключ via `store.maskedStoredKey` exposed through controller, «Деактивировать» with confirmationDialog, «Ввести ключ…» opens license sheet), `AppSettings.swift` (`SettingsTab.license`)
- Modify: `Sources/QreataApp/Views/Main/MainWindowView.swift` + `MainTopBar.swift`: sheet presentation state (`enum MainSheet: Identifiable { settings, about, license }`), trial pill capsule (text `trialBadgeText`, tap → license sheet), «Записать» gating (`!isActionAllowed` → license sheet instead of `.record`)
- Modify: `Sources/QreataApp/Views/ExportSheetView.swift` or its presenting site in `EditorWindowView` — gate export start: not allowed → message «Триал истёк. Активируйте лицензию, чтобы экспортировать.» + «Активировать…» button (callback param; fallback of record: `let isExportAllowed: Bool`, `let onLicenseRequired: () -> Void`)
- Delete: `Sources/QreataApp/Views/Settings/SettingsWindowController.swift`, `AboutWindowController.swift` (About becomes a small sheet `AboutSheetView` with same content) — status-item menu + ⌘, route to main-window sheets via AppDelegate closures
- Test: `Tests/QreataAppTests/LicenseControllerTests.swift` (temp-dir store: trial initial; expired blocks; activate with runtime-generated key flips to licensed, badge nil; bad key → Russian error, state unchanged; deactivate → trial; exact badge strings «Триал: 7 дн.», «Триал истёк»)

- [ ] Steps: TDD LicenseController; sheets + pill + gating; wire AppDelegate/status menu; full suite; commit `feat(macos): license activation sheet, trial badge, gating in main window`.

---

### Task 6: App icon + Dock app + main menu

**Files:**
- Create: `apps/macos/QreataKit/scripts/make-icon.swift` (run with `swift scripts/make-icon.swift OUT_DIR`): CoreGraphics draws 1024×1024 — full-bleed rounded-rect (corner radius 232) filled with linear gradient #F43F5E→#FB923C (top-left→bottom-right), white ring (stroke width 56, radius 240 centered) + solid white filled circle (radius 120) — the record glyph; writes PNG sizes 16,32,64,128,256,512,1024 (+@2x pairs) into `Qreata.iconset/` with Apple's naming, then the CALLER runs `iconutil -c icns`.
- Create (generated, committed): `apps/macos/QreataKit/Resources/Qreata.icns`
- Modify: `apps/macos/QreataKit/scripts/make-app.sh`: copy icns to `Contents/Resources/Qreata.icns`, add `CFBundleIconFile = Qreata` to the heredoc plist, flip `LSUIElement` to `false`.
- Modify: `Sources/QreataApp/Views/Launcher/AppDelegate.swift`: build a minimal main menu in code (`NSApp.mainMenu`): App menu («О программе Qreata» → about sheet, «Настройки…» ⌘,, «Выход» ⌘Q), Edit menu (standard selectors: Undo/Redo/Cut/Copy/Paste/Select All — required for text fields in a regular app), Window menu (Close ⌘W → hide main window, Minimize ⌘M, Zoom). `applicationShouldTerminateAfterLastWindowClosed` stays false; add `applicationShouldHandleReopen` → `mainWindowController.show()` (Dock icon click reopens).

- [ ] Steps: write generator, generate + commit icns; script/plist changes; main menu; full suite; rebuild via make-app.sh and confirm icon shows in Dock/Finder (`ls dist/Qreata.app/Contents/Resources`, `defaults read` plist keys); commit `feat(macos): app icon, Dock presence, standard main menu`.

---

### Task 7: Polish pass

**Files:** `RecordingCardView.swift`, `LibraryScreenView.swift`, `MainTopBar.swift`, `MainWindowView.swift`, `Theme.swift`.

- [ ] Card hover: `.onHover` → `withAnimation(.easeOut(0.15))` scale 1.02 + shadow(color: .black.opacity(0.35), radius: 14, y: 6); remove the redundant double-tap gesture (wave-1 deferred minor).
- [ ] «Записать» button style: capsule, gradient accent→accentSecondary, white 13pt semibold, subtle glow on hover (shadow accent.opacity(0.5) radius 10), pressed scale 0.97 — as a reusable `RecordButtonStyle` in Theme.swift.
- [ ] Grid appearance animation: cards fade/slide in on first load (staggered by index up to 8, 0.03s steps).
- [ ] Sheet transitions default; ensure every screen uses Theme spacings; search field styled (rounded 8, elevatedSurface, magnifyingglass icon).
- [ ] Full suite; commit `feat(macos): polish pass — hover, button styles, entrance animations`.

---

### Task 8: Final verification + install

- [ ] Full `swift test` foreground; `scripts/make-app.sh` rebuild + install /Applications/Qreata.app («Qreata Dev» identity); relaunch; verify via log + screenshot if possible: main window with library, Dock icon visible.
- [ ] Sanity: issue a real key (`swift run qreata-license issue --email test@qreata.ru --private-key-file ~/Qreata-keys/qreata-private.key`), simulate expired trial (temporarily move trial.json dates back — in Application Support, restore after), activate through the sheet if a manual UI check is feasible; otherwise verify through LicenseControllerTests only and note it.
- [ ] Commit fixups `fix(macos): single-window integration fixups`.

## Self-Review

- Spec coverage: window+nav (T1), library embed + focus-steal fix (T2), record embed + panel retirement (T3), editor embed + teardown (T4), sheets+license+gating (T5), icon+Dock+menu (T6), polish (T7), acceptance (T8). Licensing-spec UI items (activation window→sheet, launcher pill→top-bar pill, settings tab, gating) all in T5.
- Dead-test rulings recorded inline (T3/T4).
- Types consistent: MainScreen/MainWindowModel/LicenseController checked across tasks.
