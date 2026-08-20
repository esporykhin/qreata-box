import SwiftUI

/// Top editor toolbar: project name on the left, undo/redo, and a prominent accent
/// "Экспорт" button on the right. New in the shell redesign — the export action and its
/// `ExportViewModel` wiring were previously in `EffectsPanelView`'s bottom section; the
/// button itself moved here verbatim (same `exportViewModel.start()` call, same
/// `isExporting` disable condition), only its container and styling changed.
struct EditorToolbar: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var exportViewModel: ExportViewModel
    /// Re-checked at tap time rather than trusting a cached bool, so a trial that expired
    /// mid-session blocks the export immediately instead of waiting for a re-render.
    var checkExportAllowed: () -> Bool = { true }
    var onExportBlocked: () -> Void = {}

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Text(projectName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Spacer()

            Button {
                viewModel.undo()
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .buttonStyle(CircularSecondaryButtonStyle(diameter: 26))
            .disabled(!viewModel.canUndo)
            .help("Отменить")

            Button {
                viewModel.redo()
            } label: {
                Image(systemName: "arrow.uturn.forward")
            }
            .buttonStyle(CircularSecondaryButtonStyle(diameter: 26))
            .disabled(!viewModel.canRedo)
            .help("Повторить")

            Button {
                if checkExportAllowed() {
                    Task { await exportViewModel.start() }
                } else {
                    onExportBlocked()
                }
            } label: {
                Text("Экспорт")
            }
            .buttonStyle(.qreataPrimary)
            .fixedSize()
            .disabled(isExporting)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.sm)
        .background(Theme.Light.background)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.Light.line).frame(height: 1)
        }
    }

    /// Plain text for now (per the shell-redesign spec — inline rename is a later task);
    /// derived from the project URL's filename with its extension stripped.
    private var projectName: String {
        viewModel.projectURL.deletingPathExtension().lastPathComponent
    }

    private var isExporting: Bool {
        if case .exporting = exportViewModel.phase { return true }
        return false
    }
}
