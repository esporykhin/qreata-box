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
                VStack(alignment: .leading, spacing: 4) {
                    switch viewModel.phase {
                    case .idle:
                        idleControls
                    case .preparing:
                        Text("Подготовка…")
                    case .recording(let started):
                        recordingControls(started: started)
                    case .error(let message):
                        errorControls(message: message)
                    }
                }
                .padding(8)
                .frame(width: Self.popoverWidth, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private var idleControls: some View {
        Button("Начать запись") { showingSetup = true }
        Divider()
        Button("Открыть проект…", action: openExistingProject)
        Divider()
        Button("Выход") { NSApplication.shared.terminate(nil) }
    }

    @ViewBuilder
    private func recordingControls(started: Date) -> some View {
        RecordingTimerView(started: started)
        Button("Стоп") {
            Task {
                if let url = await viewModel.stopRecording() {
                    openWindow(value: url)
                }
            }
        }
        Button("Отменить") {
            Task { await viewModel.cancelRecording() }
        }
    }

    @ViewBuilder
    private func errorControls(message: String) -> some View {
        Text(message)
            .foregroundStyle(.red)
        Button("Начать запись") { showingSetup = true }
        Divider()
        Button("Выход") { NSApplication.shared.terminate(nil) }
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

/// Renders elapsed time as `mm:ss`, refreshing itself once a second off `started` — no
/// dependency on the recorder's own clock, so it keeps ticking even while the view model
/// is otherwise idle between renders.
private struct RecordingTimerView: View {
    let started: Date
    @State private var now = Date()

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Text(formatted)
            .monospacedDigit()
            .onReceive(timer) { now = $0 }
    }

    private var formatted: String {
        let total = max(0, Int(now.timeIntervalSince(started)))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
