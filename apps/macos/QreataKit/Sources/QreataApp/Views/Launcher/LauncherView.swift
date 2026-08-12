import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Loom-style launcher: the standalone launcher window's whole content (see
/// `LauncherWindowController`, which hosts this in its own `NSPanel` — this used to be a
/// `MenuBarExtra(.window)` popover; that hosting changed, this view's job (swap content
/// entirely based on `RecorderViewModel.phase`) did not). Idle (live camera self-preview +
/// big round record button + compact setting rows), recording (large timer + preview +
/// СТОП + Отмена/Пауза/Перезапустить), or an error message.
///
/// No `\.openWindow` environment here anymore — this view isn't hosted inside a SwiftUI
/// `Scene` (a standalone `NSPanel` isn't one), so `viewModel.openEditorAfterStop` is wired
/// once, by `AppDelegate`, straight to `EditorWindowManager.open(projectURL:)` instead of
/// being wired here on `onAppear` the way it was when the launcher was scene-hosted.
public struct LauncherView: View {
    @ObservedObject var viewModel: RecorderViewModel
    /// Tee'd to the launcher's recording-state preview (`LauncherRecordingView`) — the
    /// SAME live camera frames the floating bubble shows, via
    /// `RecorderViewModel.cameraFrameSink`. See `AppDelegate`'s wiring.
    let cameraFrameMulticast: Multicast<CVPixelBuffer>

    @StateObject private var selfPreview = SelfPreviewController()

    public init(viewModel: RecorderViewModel, cameraFrameMulticast: Multicast<CVPixelBuffer>) {
        self.viewModel = viewModel
        self.cameraFrameMulticast = cameraFrameMulticast
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            titleRow

            switch viewModel.phase {
            case .idle:
                LauncherIdleView(viewModel: viewModel, selfPreview: selfPreview,
                                 onOpenExistingProject: openExistingProject)
            case .preparing:
                Text("Подготовка…")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .recording:
                LauncherRecordingView(viewModel: viewModel, cameraFrameMulticast: cameraFrameMulticast)
            case .error(let message):
                errorView(message: message)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Theme.editorBackground)
        .onAppear {
            // The CRITICAL ordering (self-preview's camera fully released before a real
            // recording tries to claim it) goes through this awaited handoff, not the
            // reactive `onChange(of: viewModel.phase)` below — that one is only a backup
            // for every other way the panel can leave the idle state (closing the
            // window, toggling the camera off, switching devices), where nothing is
            // racing to grab the same device a moment later.
            viewModel.preRecordingHandoff = { await selfPreview.stop() }
            updateSelfPreview()
        }
        // Backup path: self-preview must never run once the panel isn't showing idle
        // (camera toggled off, window closed, or — redundantly with `preRecordingHandoff`
        // above — a recording starting). Fire-and-forget is fine here: by the time any of
        // these fire during an actual recording start, `preRecordingHandoff` has already
        // awaited the SAME teardown to completion; this is just cleanup for every other
        // case (`stop()` on an already-stopped controller resolves immediately — see its
        // doc comment).
        .onDisappear { Task { await selfPreview.stop() } }
        .onChange(of: viewModel.phase) { _, _ in updateSelfPreview() }
        .onChange(of: viewModel.cameraEnabled) { _, _ in updateSelfPreview() }
        .onChange(of: viewModel.selectedCameraID) { _, _ in updateSelfPreview() }
    }

    private var titleRow: some View {
        HStack {
            Text("QREATA")
                .font(.system(size: 12, weight: .bold))
                .tracking(1.2)
            Spacer()
            Text("0.1.0")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.top, Theme.Spacing.md)
    }

    @ViewBuilder
    private func errorView(message: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Spacer()

            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(Theme.danger)

            if viewModel.lastErrorKind == .permission {
                Button("Открыть настройки") {
                    PermissionsServiceLive().openSettings(for: .screen)
                }
                .buttonStyle(.qreataSecondary)
            }

            Button("Записать") {
                Task { await viewModel.startRecording() }
            }
            .buttonStyle(.qreataPrimary)

            Spacer()
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.bottom, Theme.Spacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Idle-only, camera-toggle-only: the self-preview session is torn down for every
    /// other phase (a real recording is using — or about to use — the camera via its own,
    /// entirely separate `CameraTrackRecorderLive` session) and whenever the camera
    /// toggle itself is off (no point holding the device open, camera indicator light and
    /// all, for a preview nobody asked to see).
    private func updateSelfPreview() {
        guard case .idle = viewModel.phase, viewModel.cameraEnabled else {
            Task { await selfPreview.stop() }
            return
        }
        selfPreview.start(deviceID: viewModel.selectedCameraID)
    }

    private func openExistingProject() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Открыть"
        if let qreataProjectType = UTType(filenameExtension: "qreataproj", conformingTo: .folder) {
            panel.allowedContentTypes = [qreataProjectType]
        }
        // This is an `LSUIElement` (menu-bar-only) app, so without an explicit activation
        // the panel can open behind other windows / not take key focus.
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        viewModel.openEditorAfterStop?(url)
    }
}
