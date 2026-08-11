import SwiftUI

@main
struct QreataApp: App {
    @StateObject private var recorderViewModel: RecorderViewModel
    /// Owns the floating camera preview bubble's lifecycle; retained for the app's
    /// lifetime alongside the view model that drives it.
    private let cameraPreviewController: CameraPreviewWindowController
    /// Fans live camera frames out to every current consumer — the floating bubble
    /// (always subscribed) and the launcher popover's recording-state preview
    /// (`LauncherRecordingView`, subscribed only while shown). See `Multicast`'s doc
    /// comment.
    private let cameraFrameMulticast = Multicast<CVPixelBuffer>()

    init() {
        // Two-phase construction: `sessionFactory` needs to read the view model's current
        // device selection at recording time, but the view model itself needs the factory
        // to be constructed first. `vm` is captured by the closure and assigned right after.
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
        })
        vm.cameraPreviewPresenter = { session in
            previewController.present(session: session)
        }
        vm.recordingHUDPresenter = { show in
            previewController.presentHUD(show)
        }
        // The bubble is always subscribed (it no-ops internally when not currently
        // shown/no effect active — see `CameraPreviewWindowController.updateFrame`); the
        // launcher's recording-state preview subscribes/unsubscribes itself on
        // appear/disappear (`LauncherRecordingView`).
        multicast.subscribe("bubble") { pixelBuffer in
            previewController.updateFrame(pixelBuffer)
        }
        // `broadcast` is `@MainActor`-isolated (the whole `Multicast` is), but frames
        // arrive on `CameraTrackRecorderLive`'s own delegate queue — hop back explicitly,
        // same pattern as `PlayerController`'s seek completion handlers.
        vm.cameraFrameSink = { pixelBuffer in
            Task { @MainActor in
                multicast.broadcast(pixelBuffer)
            }
        }
        previewController.viewModel = vm
        _recorderViewModel = StateObject(wrappedValue: vm)
    }

    var body: some Scene {
        // A compact icon rather than a text label: on a crowded/notched menu bar, wide
        // text labels can silently overflow off-screen (macOS just drops the item),
        // whereas a single SF Symbol always fits. Filled while recording so there's a
        // visible cue without needing to open the popover.
        MenuBarExtra {
            LauncherView(viewModel: recorderViewModel, cameraFrameMulticast: cameraFrameMulticast)
        } label: {
            Image(systemName: menuBarIconName)
        }
        // `.menu` (the default) renders the content as an NSMenu, which can't host a
        // `.sheet` — presenting one just closes the menu with nothing shown. `.window`
        // gives the popover a real window, so sheets/inline content both work.
        .menuBarExtraStyle(.window)

        WindowGroup("Редактор", for: URL.self) { $projectURL in
            if let projectURL {
                EditorWindowLoaderView(projectURL: projectURL)
            } else {
                // Guards against a blank restored window (e.g. macOS re-opening the
                // group with no URL) reading as a launch bug rather than "nothing to show".
                Text("Откройте проект через меню-бар")
                    .frame(width: 320, height: 180)
            }
        }
        .defaultSize(width: 1100, height: 720)
    }

    private var menuBarIconName: String {
        if case .recording = recorderViewModel.phase {
            return "record.circle.fill"
        }
        return "record.circle"
    }
}
