import AppKit
import SwiftUI

/// Owns the app's whole non-scene lifecycle: the menu-bar status item, the standalone
/// launcher window, the floating camera bubble, and editor windows opened from the
/// launcher's "Записать"/"Открыть проект…" flows.
///
/// Replaces the construction that used to live in `QreataApp.init()` back when the
/// launcher was a `MenuBarExtra(.window)` popover — that scene-based hosting supplied
/// `\.openWindow` for free; a standalone `NSPanel` hosted outside any `Scene` does not,
/// so editor windows are opened directly here (`EditorWindowManager`) instead of through
/// `WindowGroup`/`openWindow`. `QreataApp`'s `body` now has no scenes of its own — an
/// `LSUIElement` menu-bar app needs no visible scene at launch, and every window this app
/// shows (launcher panel, editor) is opened explicitly through an `NSWindow`/`NSPanel`
/// controller instead.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var recorderViewModel: RecorderViewModel!
    private var cameraPreviewController: CameraPreviewWindowController!
    private var launcherWindowController: LauncherWindowController!
    private var statusItemController: StatusItemController!
    private var editorWindowManager: EditorWindowManager!
    private var settingsWindowController: SettingsWindowController!
    private var aboutWindowController: AboutWindowController!
    private var mainWindowModel: MainWindowModel!
    private var mainWindowController: MainWindowController!
    private let cameraFrameMulticast = Multicast<CVPixelBuffer>()
    private let settings = AppSettings()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Two-phase construction: `sessionFactory` needs to read the view model's current
        // device selection at recording time, but the view model itself needs the factory
        // to be constructed first. `vm` is captured by the closure and assigned right
        // after — same pattern `QreataApp.init()` used before this file existed.
        let previewController = CameraPreviewWindowController()
        cameraPreviewController = previewController
        let multicast = cameraFrameMulticast
        let editorManager = EditorWindowManager()
        editorWindowManager = editorManager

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
        vm.openEditorAfterStop = { url in editorManager.open(projectURL: url) }
        previewController.viewModel = vm
        recorderViewModel = vm

        let windowModel = MainWindowModel()
        mainWindowModel = windowModel
        let mainController = MainWindowController(model: windowModel) {
            MainWindowView(model: windowModel, directoryProvider: { [weak vm] in
                vm?.projectsDirectory ?? RecorderViewModel.defaultProjectDirectory
            })
        }
        mainWindowController = mainController

        // Shows the single main window on the library screen — used by both the launcher
        // window's "Мои записи" button and the status-item context menu below.
        let showLibrary = { [weak mainController, weak windowModel] in
            mainController?.show()
            windowModel?.go(to: .library)
        }

        let windowController = LauncherWindowController(viewModel: vm, onShowLibrary: showLibrary)
        launcherWindowController = windowController
        let settingsController = SettingsWindowController(settings: settings, onDirectoryChange: { [weak vm, weak windowModel] newDirectory in
            vm?.projectDirectory = newDirectory ?? RecorderViewModel.defaultProjectDirectory
            // Bumps the library screen's refresh token so it reloads its entries in place —
            // the main window is never re-shown, so this never steals focus.
            windowModel?.bumpLibraryRefresh()
        })
        settingsWindowController = settingsController
        let aboutController = AboutWindowController()
        aboutWindowController = aboutController

        statusItemController = StatusItemController(windowController: windowController,
                                                      cameraPreviewController: previewController,
                                                      viewModel: vm,
                                                      onShowMainWindow: { [weak mainController] in
                                                          mainController?.show()
                                                      },
                                                      onShowLibrary: showLibrary,
                                                      onShowSettings: { [weak settingsController] in
                                                          settingsController?.show()
                                                      },
                                                      onShowAbout: { [weak aboutController] in
                                                          aboutController?.show()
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
