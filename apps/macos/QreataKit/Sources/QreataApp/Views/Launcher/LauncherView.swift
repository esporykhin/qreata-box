import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Loom-style launcher: the menu-bar popover's whole content. A compact vertical panel
/// (~320pt wide) whose content swaps entirely based on `RecorderViewModel.phase` — idle
/// (live camera self-preview + compact setting rows + "Записать"), recording (large
/// timer + preview + Отмена/Пауза/СТОП), or an error message. Replaces the previous
/// two-screen flow (`MenuBarView` showing a plain idle list, with a separate
/// `RecordSetupView` screen swapped in for settings) — every setting now lives on the one
/// idle screen, Loom-style.
///
/// `MenuBarExtra` renders as an `NSMenu` by default, which can't host a `.sheet` — a
/// sheet presented from menu content just closes the menu with nothing shown. `QreataApp`
/// opts into `.menuBarExtraStyle(.window)` so the popover is a real window, and every
/// phase's content is swapped in-place here rather than sheeted.
public struct LauncherView: View {
    @ObservedObject var viewModel: RecorderViewModel
    /// Tee'd to the launcher's recording-state preview (`LauncherRecordingView`) — the
    /// SAME live camera frames the floating bubble shows, via
    /// `RecorderViewModel.cameraFrameSink`. See `QreataApp`'s wiring.
    let cameraFrameMulticast: Multicast<CVPixelBuffer>

    @StateObject private var selfPreview = SelfPreviewController()
    @Environment(\.openWindow) private var openWindow

    private static let panelWidth: CGFloat = 320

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
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.bottom, Theme.Spacing.md)
            case .recording:
                LauncherRecordingView(viewModel: viewModel, cameraFrameMulticast: cameraFrameMulticast)
            case .error(let message):
                errorView(message: message)
            }
        }
        .frame(width: Self.panelWidth, alignment: .leading)
        // Lets the camera bubble's hover pill and the camera-off HUD pill (both AppKit,
        // no `openWindow` environment of their own) reuse this exact "open the finished
        // project" flow — see `CameraPreviewWindowController.performStop`.
        .onAppear {
            viewModel.openEditorAfterStop = { url in openWindow(value: url) }
            // The CRITICAL ordering (self-preview's camera fully released before a real
            // recording tries to claim it) goes through this awaited handoff, not the
            // reactive `onChange(of: viewModel.phase)` below — that one is only a backup
            // for every other way the panel can leave the idle state (closing the
            // popover, toggling the camera off, switching devices), where nothing is
            // racing to grab the same device a moment later.
            viewModel.preRecordingHandoff = { await selfPreview.stop() }
            updateSelfPreview()
        }
        // Backup path: self-preview must never run once the panel isn't showing idle
        // (camera toggled off, popover closed, or — redundantly with `preRecordingHandoff`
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

            Button("Выход") { NSApplication.shared.terminate(nil) }
                .buttonStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.bottom, Theme.Spacing.md)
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
        openWindow(value: url)
    }
}
