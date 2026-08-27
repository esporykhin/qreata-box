import AppKit
import SwiftUI

/// The launcher footer's "Мои записи" control — replaces the old "Открыть проект…" link,
/// which the user reported not understanding at all ("Открыть проект я вообще не понимаю
/// что это такое"). Opens a menu listing the most recent recordings by human date
/// ("12 авг, 14:03") instead of asking the user to navigate a file-open panel; picking one
/// opens it straight in the editor, same as double-clicking a `.qreataproj` used to.
struct RecordingsMenuButton: View {
    @ObservedObject var viewModel: RecorderViewModel
    let onShowLibrary: () -> Void
    @State private var isHovering = false

    private var directory: URL { viewModel.projectsDirectory }
    private var entries: [RecordingEntry] { RecordingsLibrary.entries(in: directory) }

    var body: some View {
        Menu {
            if entries.isEmpty {
                Text(QreataL10n.tr("library.noRecordings"))
            } else {
                ForEach(entries) { entry in
                    Button(rowTitle(for: entry)) {
                        viewModel.openEditorAfterStop?(entry.url)
                    }
                }
                Divider()
            }
            Button(QreataL10n.tr("library.openLibrary")) {
                onShowLibrary()
            }
            Button(QreataL10n.tr("library.showInFinder")) {
                showInFinder()
            }
        } label: {
            Text(QreataL10n.tr("library.myRecordings"))
                .font(.system(size: 11))
                .foregroundStyle(Theme.Launcher.textMuted)
                .underline(isHovering)
                .padding(.horizontal, 6)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(height: 24)
        .onHover { isHovering = $0 }
    }

    private func rowTitle(for entry: RecordingEntry) -> String {
        guard let duration = entry.duration else { return entry.title }
        return "\(entry.title) · \(RecordingsLibrary.formattedDuration(duration))"
    }

    /// Ensures the directory exists before asking Finder to show it — on a fresh install
    /// with zero recordings yet, `~/Movies/Qreata` may not have been created at all
    /// (`RecorderViewModel.startRecording()` only creates it on the first actual
    /// recording), and Finder can't reveal a folder that isn't there.
    private func showInFinder() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: directory.path)
    }
}
