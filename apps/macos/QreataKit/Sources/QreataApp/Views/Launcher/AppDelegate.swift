import AppKit
import Combine
import Licensing
import SwiftUI

/// Owns the app's whole non-scene lifecycle: the menu-bar status item, the single main
/// window (library/record/editor screens), and the floating camera bubble.
///
/// Replaces the construction that used to live in `QreataApp.init()` back when the
/// launcher was a `MenuBarExtra(.window)` popover — that scene-based hosting supplied
/// `\.openWindow` for free; the main window's `NSWindow` hosted outside any `Scene` does
/// not, so the editor screen is reached by navigating `MainWindowModel` instead of through
/// `WindowGroup`/`openWindow`. `QreataApp`'s `body` now has no scenes of its own — an
/// `LSUIElement` menu-bar app needs no visible scene at launch, and every window this app
/// shows (only the main window now — Settings/About/License moved from their own
/// `NSWindow`s to sheets over it) is opened explicitly through an `NSWindow` controller
/// instead.
///
/// RECORDING: the record screen lives embedded in the main window (`RecordScreenView`,
/// reached via `MainWindowModel.go(to: .record)`), replacing the old standalone floating
/// launcher panel (`LauncherWindowController`, deleted). The main window still hides
/// itself the instant a recording actually starts — see `phaseCancellable` below, which
/// takes over the auto-hide the old panel used to do internally — so there is never a
/// moment with both the main window AND the floating camera bubble/HUD visible at once.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var recorderViewModel: RecorderViewModel!
    private var cameraPreviewController: CameraPreviewWindowController!
    private var statusItemController: StatusItemController!
    private var mainWindowModel: MainWindowModel!
    private var mainWindowController: MainWindowController!
    private var licenseController: LicenseController!
    private let cameraFrameMulticast = Multicast<CVPixelBuffer>()
    private let settings = AppSettings()
    /// Auto-hides the main window the instant a recording actually starts — the main-window
    /// equivalent of the old `LauncherWindowController`'s internal `phaseCancellable`.
    /// Subscribed once, here, since the main window (unlike the old panel) isn't torn down
    /// and rebuilt between shows.
    private var phaseCancellable: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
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
                              displayID: vm.selectedDisplayID,
                              cameraPreviewPresenter: vm.cameraPreviewPresenter,
                              cameraFrameSink: vm.cameraFrameSink)
        }, projectDirectory: settings.effectiveRecordingsDirectory)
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
        previewController.viewModel = vm
        recorderViewModel = vm

        let windowModel = MainWindowModel()
        mainWindowModel = windowModel
        let license = LicenseController()
        licenseController = license
        let onDirectoryChange: (URL?) -> Void = { [weak vm, weak windowModel] newDirectory in
            vm?.projectDirectory = newDirectory ?? RecorderViewModel.defaultProjectDirectory
            // Bumps the library screen's refresh token so it reloads its entries in place —
            // the main window is never re-shown, so this never steals focus.
            windowModel?.bumpLibraryRefresh()
        }
        let mainController = MainWindowController(model: windowModel) {
            MainWindowView(model: windowModel, recorderViewModel: vm, licenseController: license,
                           settings: self.settings, directoryProvider: { [weak vm] in
                vm?.projectsDirectory ?? RecorderViewModel.defaultProjectDirectory
            }, onDirectoryChange: onDirectoryChange)
        }
        mainWindowController = mainController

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
        windowModel.recordTeardown = { [weak vm] in vm?.cameraPreviewEnabled = false }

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
                                                          windowModel?.sheet = .settings
                                                      },
                                                      onShowAbout: { [weak mainController, weak windowModel] in
                                                          mainController?.show()
                                                          windowModel?.sheet = .about
                                                      })

        // The single main window is the primary app surface. Recording stays one click
        // away in the menu bar, while launching the app no longer opens an idle camera
        // preview.
        mainController.show()

    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // `LSUIElement` menu-bar app: closing the launcher window (or every editor
        // window) must never quit the app — only the status item's "Выход" or Cmd+Q does.
        false
    }
}
