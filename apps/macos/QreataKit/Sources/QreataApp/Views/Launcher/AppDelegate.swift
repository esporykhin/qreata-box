import AppKit
import Combine
import Licensing
import Recorder
import Sparkle
import SwiftUI

/// Owns the app's whole non-scene lifecycle: the menu-bar status item, the single main
/// window (library/record/editor screens), and the floating camera bubble.
///
/// Replaces the construction that used to live in `QreataApp.init()` back when the
/// launcher was a `MenuBarExtra(.window)` popover — that scene-based hosting supplied
/// `\.openWindow` for free; the main window's `NSWindow` hosted outside any `Scene` does
/// not, so the editor screen is reached by navigating `MainWindowModel` instead of through
/// `WindowGroup`/`openWindow`. `QreataApp`'s `body` has no scenes of its own beyond the
/// empty `Settings` placeholder — this app is a regular, Dock-visible app
/// (`LSUIElement = false`), and every window it shows (only the main window now —
/// Settings/About/License moved from their own `NSWindow`s to sheets over it) is opened
/// explicitly through an `NSWindow` controller from here, in `applicationDidFinishLaunching`.
///
/// RECORDING: the record screen lives embedded in the main window (`RecordScreenView`,
/// reached via `MainWindowModel.go(to: .record)`), replacing the old standalone floating
/// launcher panel (`LauncherWindowController`, deleted). The main window still hides
/// itself the instant a recording actually starts — see `phaseCancellable` below, which
/// takes over the auto-hide the old panel used to do internally — so there is never a
/// moment with both the main window AND the floating camera bubble/HUD visible at once.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let updaterController = SPUStandardUpdaterController(
        // Local builds have no signing key; starting Sparkle in that configuration
        // presents a blocking error before the user can reach the library.
        startingUpdater: !(Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )
    private var recorderViewModel: RecorderViewModel!
    private var cameraPreviewController: CameraPreviewWindowController!
    private var statusItemController: StatusItemController!
    private var mainWindowModel: MainWindowModel!
    private var mainWindowController: MainWindowController!
    private var licenseController: LicenseController!
    private var driveController: GoogleDriveController!
    private let cameraFrameMulticast = Multicast<CVPixelBuffer>()
    private let settings = AppSettings()
    private let usage = UsageMeasurement.shared
    /// Auto-hides the main window the instant a recording actually starts — the main-window
    /// equivalent of the old `LauncherWindowController`'s internal `phaseCancellable`.
    /// Subscribed once, here, since the main window (unlike the old panel) isn't torn down
    /// and rebuilt between shows.
    private var phaseCancellable: AnyCancellable?
    /// Re-reads license state whenever the app becomes active (e.g. the user switches back
    /// after leaving it running overnight), so the trial pill's day-count in `MainTopBar`
    /// stays current even if no gate site happened to fire a refresh in between.
    private var didBecomeActiveObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        usage.begin()
        // Two-phase construction: `sessionFactory` needs to read the view model's current
        // device selection at recording time, but the view model itself needs the factory
        // to be constructed first. `vm` is captured by the closure and assigned right
        // after — same pattern `QreataApp.init()` used before this file existed.
        let previewController = CameraPreviewWindowController()
        cameraPreviewController = previewController
        let multicast = cameraFrameMulticast

        var vm: RecorderViewModel!
        vm = RecorderViewModel(sessionFactory: { configuration in
            SessionHandleLive(configuration: configuration,
                              cameraID: vm.selectedCameraID,
                              micID: vm.selectedMicID,
                              captureTarget: vm.captureTarget,
                              capturePrivacyPolicy: vm.capturePrivacyPolicy,
                              cameraPreviewPresenter: vm.cameraPreviewPresenter,
                              cameraFrameSink: vm.cameraFrameSink)
        }, projectDirectory: settings.effectiveRecordingsDirectory, settings: settings)
        vm.cameraPreviewPresenter = { session in
            previewController.present(session: session)
        }
        vm.recordingHUDPresenter = { show in
            previewController.presentHUD(show)
        }
        multicast.subscribe("bubble") { pixelBuffer in
            previewController.updateFrame(pixelBuffer)
        }
        vm.cameraFrameSink = { pixelBuffer in
            Task { @MainActor in
                multicast.broadcast(pixelBuffer)
            }
        }
        vm.onRecordingCompleted = { [weak self] in self?.usage.record(.firstRecording) }
        previewController.viewModel = vm
        recorderViewModel = vm

        let windowModel = MainWindowModel()
        mainWindowModel = windowModel
        let license = LicenseController()
        licenseController = license
        // Google Drive is Qreata's own integration, not something the user configures:
        // Client ID/Secret come solely from the `QreataGoogleClientID`/
        // `QreataGoogleClientSecret` Info.plist keys `make-app.sh` bakes in at build time
        // (empty string in a build with no credentials configured ships this feature
        // disabled — `AccountsScreenView` shows a "coming soon" message instead of any
        // developer-facing field — see docs/macos-google-drive-setup.md).
        let drive = GoogleDriveController(
            clientIDProvider: {
                let bundled = Bundle.main.infoDictionary?["QreataGoogleClientID"] as? String
                let trimmed = bundled?.trimmingCharacters(in: .whitespacesAndNewlines)
                return (trimmed?.isEmpty ?? true) ? nil : trimmed
            },
            // Google requires `client_secret` in the token/refresh exchange for
            // Desktop-type OAuth clients even with PKCE — see
            // docs/macos-google-drive-setup.md §3.
            clientSecretProvider: {
                let bundled = Bundle.main.infoDictionary?["QreataGoogleClientSecret"] as? String
                let trimmed = bundled?.trimmingCharacters(in: .whitespacesAndNewlines)
                return (trimmed?.isEmpty ?? true) ? nil : trimmed
            },
            transport: URLSessionTransport(),
            tokens: KeychainTokenStore(),
            openURL: { NSWorkspace.shared.open($0) }
        )
        driveController = drive
        let onDirectoryChange: (URL?) -> Void = { [weak vm, weak windowModel] newDirectory in
            vm?.projectDirectory = newDirectory ?? RecorderViewModel.defaultProjectDirectory
            // Bumps the library screen's refresh token so it reloads its entries in place —
            // the main window is never re-shown, so this never steals focus.
            windowModel?.bumpLibraryRefresh()
        }
        let onPrivacyChange: (CapturePrivacyPolicy) -> Void = { [weak vm] policy in
            vm?.capturePrivacyPolicy = policy
        }
        let mainController = MainWindowController(model: windowModel) {
            MainWindowView(model: windowModel, recorderViewModel: vm, licenseController: license,
                           driveController: drive,
                           settings: self.settings, directoryProvider: { [weak vm] in
                vm?.projectsDirectory ?? RecorderViewModel.defaultProjectDirectory
            }, onDirectoryChange: onDirectoryChange, onPrivacyChange: onPrivacyChange)
        }
        mainWindowController = mainController

        // Recovery is started before the first library refresh. The window can appear
        // immediately, while AVAsset probes run off the main actor; when they finish the
        // library refreshes in place and shows a recovered/interrupted badge. A corrupt
        // package is isolated by RecoveryCoordinator and logged, so startup never blocks
        // on one damaged take.
        let recoveryDirectory = settings.effectiveRecordingsDirectory
        Task.detached(priority: .userInitiated) {
            let result = await RecoveryCoordinator().scan(in: recoveryDirectory)
            for diagnostic in result.diagnostics {
                FileLog.log("startup recovery \(diagnostic.kind.rawValue): \(diagnostic.projectURL.path) — \(diagnostic.detail)")
            }
            NotificationCenter.default.post(name: .qreataRecoveryDidFinish, object: nil)
        }

        // Stopping a recording always returns to the main window, on the editor screen for
        // the project that was just recorded — replaces the old `EditorWindowManager.open`
        // call, which opened a separate scene-hosted editor window.
        vm.openEditorAfterStop = { [weak mainController, weak windowModel] url in
            mainController?.show()
            windowModel?.go(to: .editor(url))
        }

        // Leaving the record screen (navigating elsewhere in `MainWindowModel`) always
        // revokes the opt-in idle preview — a safety net alongside `LauncherView`'s own
        // `onDisappear`, which already does the same thing when its view is removed from
        // the hierarchy.
        windowModel.recordTeardown = { [weak vm] in
            vm?.cameraPreviewEnabled = false
            vm?.cancelAppendPreparation()
        }

        // Shows the single main window on the library screen — used by both the status-item
        // context menu below and `RecordScreenView`'s close/"Мои записи" actions.
        let showLibrary = { [weak mainController, weak windowModel] in
            mainController?.show()
            windowModel?.go(to: .library)
        }

        // Loom-style: the instant a recording actually starts, the main window gets out of
        // the way — only the floating camera bubble (or the HUD pill when the camera is
        // off) stays on screen. `StatusItemController` separately makes sure a click on the
        // menu-bar icon WHILE recording re-surfaces the bubble/HUD instead of reopening the
        // main window, so no capability is lost.
        phaseCancellable = vm.$phase
            .receive(on: DispatchQueue.main)
            .sink { [weak mainController] phase in
                if case .recording = phase { mainController?.hide() }
            }

        // «Настройки…»/«О программе Qreata» in the status-item context menu show the main
        // window, then set its sheet — replaces the old `SettingsWindowController`/
        // `AboutWindowController` pair, which opened their own separate `NSWindow`s.
        statusItemController = StatusItemController(cameraPreviewController: previewController,
                                                      viewModel: vm,
                                                      onShowMainWindow: { [weak mainController] in
                                                          mainController?.show()
                                                      },
                                                      onShowLibrary: showLibrary,
                                                      onShowSettings: { [weak mainController, weak windowModel] in
                                                          mainController?.show()
                                                          windowModel?.openSettings()
                                                      },
                                                      onShowAbout: { [weak mainController, weak windowModel] in
                                                          mainController?.show()
                                                          windowModel?.go(to: .about)
                                                      })

        // The single main window is the primary app surface. Recording stays one click
        // away in the menu bar, while launching the app no longer opens an idle camera
        // preview.
        mainController.show()

        didBecomeActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak license] _ in
            Task { @MainActor in
                license?.refresh()
            }
        }

        NSApp.mainMenu = Self.buildMainMenu(mainWindowController: mainController,
                                            windowModel: windowModel,
                                            updaterController: updaterController)

        openLatestRecordingIfRequested(windowModel: windowModel, mainController: mainController)
        showLicenseSheetIfRequested(windowModel: windowModel, mainController: mainController)
        showScreenIfRequested(windowModel: windowModel, mainController: mainController)
    }

    /// DEBUG ONLY — jumps straight to a sidebar screen (`--screen settings|accounts|about`)
    /// for real-window screenshot verification: these screens are normally only reachable
    /// via a click on a sidebar row, which a headless launch can't drive. No-op unless
    /// `--screen <value>` is explicitly passed on the command line with a recognized value.
    private func showScreenIfRequested(windowModel: MainWindowModel, mainController: MainWindowController) {
        let arguments = CommandLine.arguments
        guard let flagIndex = arguments.firstIndex(of: "--screen"), flagIndex + 1 < arguments.count else { return }
        let value = arguments[flagIndex + 1]
        let screen: MainScreen
        switch value {
        case "settings": screen = .settings
        case "accounts": screen = .accounts
        case "about": screen = .about
        default:
            FileLog.log("--screen: unrecognized value \(value)")
            return
        }
        mainController.show()
        windowModel.go(to: screen)
    }

    /// DEBUG ONLY — opens the license sheet directly after launch (`model.sheet = .license`)
    /// for real-window screenshot verification: the sheet is normally only reachable via a
    /// click on the sidebar's license row, which a headless launch can't drive. No-op unless
    /// `--show-license-sheet` is explicitly passed on the command line.
    private func showLicenseSheetIfRequested(windowModel: MainWindowModel, mainController: MainWindowController) {
        guard CommandLine.arguments.contains("--show-license-sheet") else { return }
        mainController.show()
        windowModel.sheet = .license
    }

    /// DEBUG ONLY — reuses the same open path the library screen's "open" card uses
    /// (`MainWindowModel.go(to: .editor(url))`) to jump straight into the editor for the
    /// newest recording, for real-window screenshot verification loops (`--open-latest`)
    /// that can't drive a real click on a library card headlessly. `--panels-open` also
    /// forces `.layout` as the initial contextual-panel tool so both side panels (rail's
    /// contextual panel + script panel, which is open by default already) render in the
    /// same screenshot. Both flags are no-ops unless explicitly passed on the command
    /// line, so this is harmless in a normal production launch.
    private func openLatestRecordingIfRequested(windowModel: MainWindowModel, mainController: MainWindowController) {
        let arguments = CommandLine.arguments
        guard arguments.contains("--open-latest") else { return }
        guard let latest = RecordingsLibrary.allEntries(in: settings.effectiveRecordingsDirectory).first else {
            FileLog.log("--open-latest: no recordings found in \(settings.effectiveRecordingsDirectory.path)")
            return
        }
        if arguments.contains("--panels-open") {
            windowModel.debugForcedInitialTool = .layout
        }
        mainController.show()
        windowModel.go(to: .editor(latest.url))
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Now a regular (Dock-visible) app rather than an `LSUIElement` menu-bar app, but
        // closing the main window (or every editor window) still must never quit the app —
        // only the status item's "Выход", the App menu's "Выход", or Cmd+Q does.
        false
    }

    /// Dock icon click (with no window visible) re-shows the single main window — the
    /// regular-app equivalent of the status item's left click. Mirrors
    /// `StatusItemController.toggleOrFocusRecording`'s guard: while a recording is in
    /// progress, the main window is deliberately hidden (see `phaseCancellable` above) so it
    /// must never be dragged back over the camera bubble/HUD — this brings the bubble
    /// forward instead.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if case .recording = recorderViewModel.phase {
            cameraPreviewController.bringToFront()
        } else {
            mainWindowController.show()
        }
        return false
    }

    /// Builds the standard main menu now that the app is a regular (Dock-visible,
    /// `LSUIElement = false`) app rather than a menu-bar-only utility — a regular app is
    /// expected to have an App/Edit/Window menu, and text fields across the main window
    /// need the standard Edit selectors (Cut/Copy/Paste/etc.) wired up to work at all.
    private static func buildMainMenu(mainWindowController: MainWindowController,
                                       windowModel: MainWindowModel,
                                       updaterController: SPUStandardUpdaterController) -> NSMenu {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu
        appMenu.addItem(withTitle: QreataL10n.tr("about.appMenu"), action: #selector(AppMenuTarget.showAbout),
                         keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: QreataL10n.tr("settings.menu"), action: #selector(AppMenuTarget.showSettings),
                         keyEquivalent: ",")
        if !(Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let updateItem = appMenu.addItem(withTitle: "Check for Updates…",
                                             action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
                                             keyEquivalent: "")
            updateItem.target = updaterController
        }
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: QreataL10n.tr("launcher.quit"), action: #selector(NSApplication.terminate(_:)),
                         keyEquivalent: "q")

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenuItem.submenu = editMenu
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenuItem.submenu = windowMenu
        windowMenu.addItem(withTitle: "Close", action: #selector(AppMenuTarget.closeKeyWindow), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)),
                            keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        NSApp.windowsMenu = windowMenu

        // The App menu's "About"/"Settings" items need a concrete target — they show the
        // main window then set its sheet, same as the status item's context menu — so a
        // small retained target object closes over both, since `NSMenuItem` targets are
        // weak and a closure-based `#selector` isn't possible.
        let target = AppMenuTarget(onShowAbout: { [weak mainWindowController, weak windowModel] in
            mainWindowController?.show()
            windowModel?.go(to: .about)
        }, onShowSettings: { [weak mainWindowController, weak windowModel] in
            mainWindowController?.show()
            windowModel?.openSettings()
        }, onCloseKeyWindow: { [weak mainWindowController] in
            // The single main window is never destructively closed from the Window
            // menu — Cmd+W just hides it, same as the status item's phase-driven
            // auto-hide, so its autosaved frame/state survives. Any other key window
            // (a future non-main window) gets the standard close behavior.
            // `MainWindowController` is its own window's `NSWindowDelegate` (its only
            // window), so identifying "is this the main window" doesn't need the
            // window itself to be exposed as a public property.
            if let keyWindow = NSApp.keyWindow, keyWindow.delegate !== mainWindowController {
                keyWindow.performClose(nil)
            } else {
                mainWindowController?.hide()
            }
        })
        appMenuTarget = target
        for item in appMenu.items where item.action == #selector(AppMenuTarget.showAbout)
            || item.action == #selector(AppMenuTarget.showSettings) {
            item.target = target
        }
        for item in windowMenu.items where item.action == #selector(AppMenuTarget.closeKeyWindow) {
            item.target = target
        }

        return mainMenu
    }

    /// Retains the App menu's action target for the app's lifetime — `NSMenuItem.target`
    /// is weak, so nothing else would keep it alive.
    private static var appMenuTarget: AppMenuTarget?
}

/// Action target for the App menu's "О программе Qreata"/"Настройки…" items — a plain
/// closure can't back an `@objc` `#selector`, so this small object forwards to one.
@MainActor
private final class AppMenuTarget: NSObject {
    private let onShowAbout: () -> Void
    private let onShowSettings: () -> Void
    private let onCloseKeyWindow: () -> Void

    init(onShowAbout: @escaping () -> Void, onShowSettings: @escaping () -> Void,
         onCloseKeyWindow: @escaping () -> Void) {
        self.onShowAbout = onShowAbout
        self.onShowSettings = onShowSettings
        self.onCloseKeyWindow = onCloseKeyWindow
    }

    @objc func showAbout() { onShowAbout() }
    @objc func showSettings() { onShowSettings() }
    @objc func closeKeyWindow() { onCloseKeyWindow() }
}
