import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Loom-style launcher: the standalone launcher window's whole content (see
/// `LauncherWindowController`, which hosts this in its own `NSPanel` — this used to be a
/// `MenuBarExtra(.window)` popover; that hosting changed, this view's job did not). Idle
/// (live camera self-preview + big round record button + compact setting rows) or an error
/// message — never recording-state UI: `LauncherWindowController` hides this whole window
/// the instant `viewModel.phase` becomes `.recording`, so the `.recording` case below only
/// ever renders for the single frame between that phase change firing and the window
/// actually hiding. All recording-time controls now live on the floating camera bubble's
/// hover pill / camera-off HUD pill instead (`CameraPreviewWindow.swift`).
///
/// No `\.openWindow` environment here anymore — this view isn't hosted inside a SwiftUI
/// `Scene` (a standalone `NSPanel` isn't one), so `viewModel.openEditorAfterStop` is wired
/// once, by `AppDelegate`, straight to `EditorWindowManager.open(projectURL:)` instead of
/// being wired here on `onAppear` the way it was when the launcher was scene-hosted.
public struct LauncherView: View {
    @ObservedObject var viewModel: RecorderViewModel

    @StateObject private var selfPreview = SelfPreviewController()

    public init(viewModel: RecorderViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            titleRow

            switch viewModel.phase {
            case .idle:
                LauncherIdleView(viewModel: viewModel, selfPreview: selfPreview,
                                 onOpenExistingProject: openExistingProject)
            case .preparing:
                Text("Подготовка…")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 200)
                    .padding(Theme.Spacing.md)
            case .recording:
                // Transient: `LauncherWindowController` hides this whole window the moment
                // `phase` becomes `.recording` — this frame renders, at most, for the single
                // beat between that state change and the window actually ordering out.
                Color.clear.frame(maxWidth: .infinity, minHeight: 200)
            case .error(let message):
                errorView(message: message)
            }
        }
        .frame(width: LauncherWindowController.contentWidth, alignment: .leading)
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
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(.white.opacity(0.5))
            Spacer()
            Text("0.1.0")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.5))
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.top, Theme.Spacing.md)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private func errorView(message: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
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
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.md)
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
