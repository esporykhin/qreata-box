import AppKit
import SwiftUI

/// Sheet presented over `EditorWindowView` whenever `ExportViewModel.phase != .idle` —
/// progress while exporting, a "Показать в Finder" / "Закрыть" pair once done, or the
/// failure message with a "Закрыть" once failed.
struct ExportSheetView: View {
    @ObservedObject var viewModel: ExportViewModel

    var body: some View {
        VStack(spacing: Theme.Spacing.lg) {
            switch viewModel.phase {
            case .idle:
                EmptyView()
            case .exporting(let progress):
                exportingContent(progress: progress)
            case .done(let url):
                doneContent(url: url)
            case .failed(let message):
                failedContent(message: message)
            }
        }
        .padding(Theme.Spacing.lg)
        .frame(width: 320)
    }

    private func exportingContent(progress: Double) -> some View {
        VStack(spacing: Theme.Spacing.md) {
            Text("Экспорт видео")
                .font(.headline)
            ProgressView(value: progress)
                .tint(Theme.accent)
            Button("Отменить") { viewModel.cancel() }
                .buttonStyle(.qreataSecondary)
        }
    }

    private func doneContent(url: URL) -> some View {
        VStack(spacing: Theme.Spacing.md) {
            Text("Готово!")
                .font(.headline)
            Button("Показать в Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            .buttonStyle(.qreataPrimary)
            Button("Закрыть") { viewModel.dismiss() }
                .buttonStyle(.qreataSecondary)
        }
    }

    private func failedContent(message: String) -> some View {
        VStack(spacing: Theme.Spacing.md) {
            Text(message)
                .multilineTextAlignment(.center)
            Button("Закрыть") { viewModel.dismiss() }
                .buttonStyle(.qreataSecondary)
        }
    }
}
