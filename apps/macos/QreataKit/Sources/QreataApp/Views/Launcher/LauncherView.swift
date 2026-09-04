import AppKit
import AVFoundation
import SwiftUI

/// Tella-style launcher: the recorder screen's whole content — hosted today by
/// `RecordScreenView`, which embeds it in the single main window's `.record` screen
/// (see `MainWindowView`). Two top-level screens, mutually exclusive:
///
/// 1. `PermissionsOnboardingView` — shown until screen recording has been granted once;
///    camera and microphone remain optional capabilities (see
///    `OnboardingViewModel.shouldShowOnboarding`), then never again.
/// 2. The recorder screen — full-bleed camera preview + record button + bottom bar
///    (`TellaLauncherView`) while idle, or a compact error state. Never recording-state
///    UI: `AppDelegate` hides the whole main window the instant `viewModel.phase` becomes
///    `.recording`, so the `.recording` case below only ever renders for the single frame
///    between that phase change firing and the window actually hiding. All recording-time
///    controls live on the floating camera bubble's hover pill / camera-off HUD pill
///    instead (`CameraPreviewWindow.swift`).
///
/// No `\.openWindow` environment here — this view isn't hosted inside a SwiftUI `Scene`
/// (the main window's `NSWindow` isn't one), so `viewModel.openEditorAfterStop` is wired
/// once, by `AppDelegate`, straight to showing the main window and navigating
/// `MainWindowModel` to `.editor(url)`, instead of being wired here on `onAppear`.
public struct LauncherView: View {
    @ObservedObject var viewModel: RecorderViewModel
    private let onClose: () -> Void
    private let onShowLibrary: () -> Void

    @StateObject private var selfPreview = SelfPreviewController()
    @StateObject private var onboarding = OnboardingViewModel(permissions: PermissionsServiceLive())

    public init(viewModel: RecorderViewModel,
                onClose: @escaping () -> Void = {},
                onShowLibrary: @escaping () -> Void = {}) {
        self.viewModel = viewModel
        self.onClose = onClose
        self.onShowLibrary = onShowLibrary
    }

    static let versionString = "Qreata 0.1.0"

    public var body: some View {
        Group {
            if onboarding.shouldShowOnboarding && viewModel.recordingMode == .screen {
                PermissionsOnboardingView(viewModel: onboarding, onClose: onClose) {
                    viewModel.recordingMode = .cameraOnly
                }
            } else {
                recorderContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                TellaLauncherView(viewModel: viewModel,
                                  selfPreview: selfPreview,
                                  onClose: onClose,
                                  onShowLibrary: onShowLibrary)
            case .preparing:
                Text(QreataL10n.tr("launcher.preparing"))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(Theme.Spacing.md)
            case .recording:
                // Transient: `AppDelegate` hides the whole main window the moment `phase`
                // becomes `.recording` — this frame renders, at most, for the single beat
                // between that state change and the window actually ordering out.
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
            case .error(let message):
                errorView(message: message)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .onAppear {
            // An explicitly enabled preview hands its already-negotiated camera session to
            // recording. With no preview selected, this is simply a no-op and the camera is
            // first opened by the recording itself.
            viewModel.preRecordingHandoff = { selfPreview.releaseForRecording() }
            viewModel.preRecordingRollback = { await selfPreview.stop() }
            updateSelfPreview()
        }
        .onDisappear {
            viewModel.cameraPreviewEnabled = false
            Task { await selfPreview.stop() }
        }
        .onChange(of: viewModel.phase) { _, _ in updateSelfPreview() }
        .onChange(of: viewModel.cameraEnabled) { _, _ in updateSelfPreview() }
        .onChange(of: viewModel.cameraPreviewEnabled) { _, _ in updateSelfPreview() }
        .onChange(of: viewModel.selectedCameraID) { _, _ in updateSelfPreview() }
    }

    @ViewBuilder
    private func errorView(message: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(Theme.Launcher.danger)

            if viewModel.lastErrorKind == .permission {
                Button(QreataL10n.tr("launcher.openSettings")) {
                    PermissionsServiceLive().openSettings(for: .screen)
                }
                .buttonStyle(.launcherSecondary)
            }

            Button(QreataL10n.tr("launcher.record")) {
                Task { await viewModel.startRecording() }
            }
            .buttonStyle(.launcherPrimary)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.md)
    }

    /// Preview is deliberately opt-in. `cameraEnabled` describes what the next recording
    /// captures; it is not permission to keep the physical camera open while idle.
    private func updateSelfPreview() {
        switch SelfPreviewAction.resolve(phase: viewModel.phase,
                                         cameraEnabled: viewModel.cameraEnabled,
                                         previewEnabled: viewModel.cameraPreviewEnabled) {
        case .start:
            selfPreview.start(deviceID: viewModel.selectedCameraID, phase: viewModel.phase)
        case .releaseForRecording:
            selfPreview.releaseForRecording()
        case .stop:
            Task { await selfPreview.stop() }
        }
    }
}
