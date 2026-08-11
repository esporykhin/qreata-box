import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Menu-bar popover content: idle controls, an in-progress timer + stop/cancel, or an
/// error message, driven entirely by `RecorderViewModel.phase`. A just-finished (or
/// previously recorded) project opens straight into the editor window via `openWindow`,
/// keyed on the project's `.qreataproj` URL — see `QreataApp`'s `WindowGroup(for: URL.self)`.
///
/// `MenuBarExtra` renders as an `NSMenu` by default, which can't host a `.sheet` — a
/// sheet presented from menu content just closes the menu with nothing shown. `QreataApp`
/// opts into `.menuBarExtraStyle(.window)` so the popover is a real window, and the
/// record-setup screen is swapped in inline (`showingSetup`) rather than sheeted.
public struct MenuBarView: View {
    @ObservedObject var viewModel: RecorderViewModel
    @State private var showingSetup = false
    @Environment(\.openWindow) private var openWindow

    private static let popoverWidth: CGFloat = 300

    public init(viewModel: RecorderViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        Group {
            if showingSetup {
                RecordSetupView(viewModel: viewModel, isPresented: $showingSetup)
            } else {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    titleRow

                    switch viewModel.phase {
                    case .idle:
                        idleControls
                    case .preparing:
                        Text("Подготовка…")
                            .foregroundStyle(.secondary)
                    case .recording:
                        recordingControls
                    case .error(let message):
                        errorControls(message: message)
                    }
                }
                .padding(Theme.Spacing.md)
                .frame(width: Self.popoverWidth, alignment: .leading)
            }
        }
        // Lets the camera bubble's hover pill and the camera-off HUD pill (both AppKit,
        // no `openWindow` environment of their own) reuse this exact "open the finished
        // project" flow — see `CameraPreviewWindowController.performStop`.
        .onAppear {
            viewModel.openEditorAfterStop = { url in openWindow(value: url) }
        }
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
    }

    @ViewBuilder
    private var idleControls: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Button("Начать запись") { showingSetup = true }
                .buttonStyle(.qreataPrimary)

            VStack(alignment: .leading, spacing: 2) {
                menuRow("Открыть проект…", action: openExistingProject)
                menuRow("Выход") { NSApplication.shared.terminate(nil) }
            }
        }
    }

    @ViewBuilder
    private var recordingControls: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            HStack(spacing: 8) {
                PulsingDot(isPaused: viewModel.isPaused)
                RecordingTimerView(viewModel: viewModel)
                    .font(.system(size: 20, weight: .semibold))
            }

            HStack(spacing: Theme.Spacing.sm) {
                Button("Стоп") {
                    Task {
                        if let url = await viewModel.stopRecording() {
                            openWindow(value: url)
                        }
                    }
                }
                .buttonStyle(.qreataPrimary(tint: Theme.danger))

                Button("Отменить") {
                    Task { await viewModel.cancelRecording() }
                }
                .buttonStyle(.qreataSecondary)
            }

            Button(viewModel.isPaused ? "Продолжить" : "Пауза") {
                Task {
                    if viewModel.isPaused {
                        await viewModel.resumeRecording()
                    } else {
                        await viewModel.pauseRecording()
                    }
                }
            }
            .buttonStyle(.qreataSecondary)
        }
    }

    @ViewBuilder
    private func errorControls(message: String) -> some View {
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

            Button("Начать запись") { showingSetup = true }
                .buttonStyle(.qreataPrimary)

            menuRow("Выход") { NSApplication.shared.terminate(nil) }
        }
    }

    /// Plain-text secondary row (used for "Открыть проект…" / "Выход") — full-width tap
    /// target, no button chrome, matching the idle popover's minimal secondary list.
    private func menuRow(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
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

/// Renders elapsed time as `mm:ss`, polling `viewModel.currentElapsed()` once a second
/// instead of doing wall-clock math against `phase`'s `started: Date` — the latter would
/// keep counting up through a pause, since it has no idea the session froze its own clock.
private struct RecordingTimerView: View {
    @ObservedObject var viewModel: RecorderViewModel
    @State private var elapsed: Double = 0

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Text(formatted)
            .monospacedDigit()
            .onReceive(timer) { _ in elapsed = viewModel.currentElapsed() }
            .onAppear { elapsed = viewModel.currentElapsed() }
    }

    private var formatted: String {
        let total = max(0, Int(elapsed))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

/// Small pulsing red dot next to the recording timer — stops pulsing (holds solid) while
/// paused, so its animation doesn't read as "still actively recording".
private struct PulsingDot: View {
    let isPaused: Bool
    @State private var isPulsing = false

    var body: some View {
        Circle()
            .fill(Theme.danger)
            .frame(width: 8, height: 8)
            .opacity(isPaused ? 1 : (isPulsing ? 0.35 : 1))
            .animation(isPaused ? nil : .easeInOut(duration: 0.9).repeatForever(autoreverses: true),
                       value: isPulsing)
            .onAppear { isPulsing = true }
    }
}
