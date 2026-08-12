import AppKit
import AVFoundation
import SwiftUI

/// Tella-style launcher: the standalone launcher window's whole content (see
/// `LauncherWindowController`, which hosts this in its own fixed-size `NSPanel`). Two
/// top-level screens, mutually exclusive:
///
/// 1. `PermissionsOnboardingView` — shown until every onboarding permission (camera,
///    microphone, screen recording) has been granted at least once (see
///    `OnboardingViewModel.shouldShowOnboarding`), then never again.
/// 2. The recorder screen — full-bleed camera preview + record button + bottom bar
///    (`TellaLauncherView`) while idle, or a compact error state. Never recording-state
///    UI: `LauncherWindowController` hides this whole window the instant
///    `viewModel.phase` becomes `.recording`, so the `.recording` case below only ever
///    renders for the single frame between that phase change firing and the window
///    actually hiding. All recording-time controls live on the floating camera bubble's
///    hover pill / camera-off HUD pill instead (`CameraPreviewWindow.swift`).
///
/// No `\.openWindow` environment here anymore — this view isn't hosted inside a SwiftUI
/// `Scene` (a standalone `NSPanel` isn't one), so `viewModel.openEditorAfterStop` is wired
/// once, by `AppDelegate`, straight to `EditorWindowManager.open(projectURL:)` instead of
/// being wired here on `onAppear` the way it was when the launcher was scene-hosted.
public struct LauncherView: View {
    @ObservedObject var viewModel: RecorderViewModel

    @StateObject private var selfPreview = SelfPreviewController()
    @StateObject private var onboarding = OnboardingViewModel(permissions: PermissionsServiceLive())

    public init(viewModel: RecorderViewModel) {
        self.viewModel = viewModel
    }

    static let versionString = "Qreata 0.1.0"

    /// Resolved from the recorder's current self-view shape/size choice — see
    /// `LauncherSelfViewGeometry`'s doc comment. `LauncherWindowController` resolves the
    /// SAME geometry independently (it observes `viewModel.launcherShape`/`launcherSize`
    /// directly, since it isn't a SwiftUI view) to size+mask the actual `NSPanel`; this one
    /// just keeps the SwiftUI content's own `.frame` in lockstep with that panel size.
    private var selfViewGeometry: LauncherSelfViewGeometry {
        LauncherSelfViewGeometry.resolve(shape: viewModel.launcherShape, size: viewModel.launcherSize)
    }

    public var body: some View {
        Group {
            if onboarding.shouldShowOnboarding {
                PermissionsOnboardingView(viewModel: onboarding)
            } else {
                recorderContent
            }
        }
        .frame(width: selfViewGeometry.contentSize.width, height: selfViewGeometry.contentSize.height)
        .background(Theme.Launcher.background)
        // Permission cards update live while the panel is open (polled here) and also the
        // instant the app regains focus — the common path for both camera/mic (TCC sheet)
        // and screen recording (System Settings deep link) is the user granting access in
        // another app/sheet, then switching back to Qreata.
        .onAppear { onboarding.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            onboarding.refresh()
        }
        .onReceive(Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()) { _ in
            if onboarding.shouldShowOnboarding { onboarding.refresh() }
        }
    }

    @ViewBuilder
    private var recorderContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch viewModel.phase {
            case .idle:
                TellaLauncherView(viewModel: viewModel, selfPreview: selfPreview)
            case .preparing:
                Text("Подготовка…")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(Theme.Spacing.md)
            case .recording:
                // Transient: `LauncherWindowController` hides this whole window the moment
                // `phase` becomes `.recording` — this frame renders, at most, for the single
                // beat between that state change and the window actually ordering out.
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
            case .error(let message):
                errorView(message: message)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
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
