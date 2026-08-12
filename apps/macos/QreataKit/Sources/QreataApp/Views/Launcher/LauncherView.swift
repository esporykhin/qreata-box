import AppKit
import AVFoundation
import SwiftUI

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

    /// Shown only as a tooltip on the footer's "Выход" item now (see `LauncherIdleView
    /// .footerRow`) — the old always-visible "QREATA / 0.1.0" header row was removed
    /// entirely per direct user feedback ("вот эта часть зачем? кучу места съедает"): it
    /// was pure decoration costing ~26pt of the panel's already-tight vertical budget for
    /// information nobody needed to see every time the panel was open.
    static let versionString = "Qreata 0.1.0"

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch viewModel.phase {
            case .idle:
                LauncherIdleView(viewModel: viewModel, selfPreview: selfPreview)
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
        .background(Theme.Launcher.background)
        .onAppear {
            // Warm-start (perf fix): this used to be an AWAITED full `selfPreview.stop()`
            // — tear the preview's camera down completely before `CameraTrackRecorderLive`
            // negotiated a brand-new session from scratch, paying device negotiation
            // twice per "Записать" click (confirmed ~13s lost to exactly this on a live
            // recording). `releaseForRecording()` instead just hands off which consumer
            // owns the shared `CameraSessionHubLive` session's frame slot — the session
            // itself stays running, so the recording track picks it up warm. Synchronous
            // (no hardware teardown to await), so this still safely precedes the reactive
            // `onChange(of: viewModel.phase)` below, which stays a full `stop()` — that one
            // is the backup for every OTHER way the panel can leave the idle state (closing
            // the window, toggling the camera off, switching devices), where nothing is
            // racing to grab the same device a moment later and the device really should be
            // released.
            viewModel.preRecordingHandoff = { selfPreview.releaseForRecording() }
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

    @ViewBuilder
    private func errorView(message: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(Theme.Launcher.danger)

            if viewModel.lastErrorKind == .permission {
                Button("Открыть настройки") {
                    PermissionsServiceLive().openSettings(for: .screen)
                }
                .buttonStyle(.launcherSecondary)
            }

            Button("Записать") {
                Task { await viewModel.startRecording() }
            }
            .buttonStyle(.launcherPrimary)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.md)
    }

    /// Idle-only, camera-toggle-only: the self-preview session is torn down for every
    /// other phase (a real recording is using — or about to use — the camera via its own,
    /// entirely separate `CameraTrackRecorderLive` session) and whenever the camera
    /// toggle itself is off (no point holding the device open, camera indicator light and
    /// all, for a preview nobody asked to see).
    ///
    /// P0 FIX: this guard alone used to be the ONLY thing standing between this call and
    /// `SelfPreviewController` opening a second `AVCaptureSession` on the same physical
    /// camera the recording session already owns — a live repro showed the bubble's frame
    /// delivery dying silently mid-recording right when `SelfPreviewController.start`
    /// logged opening the device again. This view's own guard stays (belt), but the actual
    /// hardware-opening guard now also lives inside `SelfPreviewController.start` itself
    /// (suspenders) — see that method's doc comment — so no caller mistake here can
    /// reopen the camera mid-recording.
    private func updateSelfPreview() {
        guard case .idle = viewModel.phase, viewModel.cameraEnabled else {
            Task { await selfPreview.stop() }
            return
        }
        selfPreview.start(deviceID: viewModel.selectedCameraID, phase: viewModel.phase)
    }
}
