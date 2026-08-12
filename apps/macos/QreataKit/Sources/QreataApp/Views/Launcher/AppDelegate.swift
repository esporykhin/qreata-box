import AppKit
import SwiftUI
import Transcription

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
    private let cameraFrameMulticast = Multicast<CVPixelBuffer>()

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
        })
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

        let windowController = LauncherWindowController(viewModel: vm)
        launcherWindowController = windowController
        statusItemController = StatusItemController(windowController: windowController,
                                                      cameraPreviewController: previewController,
                                                      viewModel: vm)

        // The launcher is the app's primary surface (like Loom) — show it on launch, not
        // just after the first click on the menu-bar icon. Still toggled by that icon
        // afterward.
        windowController.show()

        // Background prewarm: loading the CoreML transcription pipeline still takes a
        // few seconds even on the fast `.cpuAndGPU` compute-unit default (measured ~8s
        // cold / ~5s warm — see `WhisperKitEngineLive.defaultComputeOptions` for the full
        // benchmark that picked it over the ANE default's ~211s cold load). Kicking this
        // off now, low-priority and off the main actor, means the editor's "Расшифровка"
        // panel is more likely to hit an already-loaded pipeline later instead of paying
        // that cost inline. Best-effort: errors are swallowed here,
        // `TranscriptionViewModel` surfaces a proper Russian error message if the real
        // transcribe call ever fails, and `TranscriptionSection` shows a real "loading
        // the model" state for whatever wait remains even when prewarm hasn't won yet.
        Task.detached(priority: .background) {
            await WhisperKitEngineLive().prewarm()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // `LSUIElement` menu-bar app: closing the launcher window (or every editor
        // window) must never quit the app — only the status item's "Выход" or Cmd+Q does.
        false
    }
}
