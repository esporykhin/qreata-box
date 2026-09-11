import AppKit
import SwiftUI

/// Sheet presented over `EditorWindowView` whenever `ExportViewModel.phase != .idle` (or a
/// tap on «Экспорт» landed while `isExportAllowed` is `false`) — progress while exporting,
/// a "Показать в Finder" / "Закрыть" pair once done, the failure message with a "Закрыть"
/// once failed, or — while blocked — a trial-expired message with an «Активировать…» button
/// that opens the license sheet.
struct ExportSheetView: View {
    @ObservedObject var viewModel: ExportViewModel
    @ObservedObject var driveController: GoogleDriveController
    var isExportAllowed: Bool = true
    var onLicenseRequired: () -> Void = {}
    /// Opens the settings sheet on the «Аккаунты» tab — wired to the «Открыть настройки»
    /// button shown next to «Загрузить на Google Диск» when no account is connected.
    var onOpenDriveSettings: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    /// The `Task` currently running `driveController.uploadFile`, so «Отмена» has
    /// something to cancel. `nil` whenever `driveController.upload` isn't `.running`.
    @State private var uploadTask: Task<Void, Never>?
    @State private var linkCopied = false
    @State private var showCloud = false

    var body: some View {
        VStack(spacing: Theme.Spacing.lg) {
            if !isExportAllowed && viewModel.phase == .idle {
                blockedContent
            } else {
                switch viewModel.phase {
                case .idle:
                    VStack(spacing: Theme.Spacing.md) {
                        Text(QreataL10n.tr("export.video"))
                            .font(.system(size: 17, weight: .semibold))
                        Text(QreataL10n.tr("export.preparing"))
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.Light.textSecondary)
                        Button(QreataL10n.tr("export.close")) { dismiss() }
                            .buttonStyle(.qreataSecondary)
                    }
                case .exporting(let progress):
                    exportingContent(progress: progress)
                case .done(let url):
                    doneContent(url: url)
                case .failed(let message):
                    failedContent(message: message)
                }
            }
        }
        .padding(Theme.Spacing.lg)
        .frame(width: 320)
    }

    private var blockedContent: some View {
        VStack(spacing: Theme.Spacing.md) {
            Text(QreataL10n.tr("export.trialExpired"))
                .multilineTextAlignment(.center)
            Button(QreataL10n.tr("export.activate")) {
                dismiss()
                onLicenseRequired()
            }
            .buttonStyle(.qreataPrimary)
            Button(QreataL10n.tr("export.close")) { dismiss() }
                .buttonStyle(.qreataSecondary)
        }
    }

    private func exportingContent(progress: Double) -> some View {
        VStack(spacing: Theme.Spacing.md) {
            Text(QreataL10n.tr("export.video"))
                .font(.headline)
            QreataProgressBar(title: QreataL10n.tr("export.renderingFrames"), progress: progress)
            Button(QreataL10n.tr("export.cancelAction")) { viewModel.cancel() }
                .buttonStyle(.qreataSecondary)
        }
        // Clears any leftover Google Drive upload state from a previous export the
        // instant a new one starts — `driveController` outlives this sheet, so without
        // this a re-export would reopen straight onto a stale "Ссылка скопирована" from
        // the last one.
        .onAppear {
            driveController.resetUpload()
            uploadTask = nil
            linkCopied = false
        }
    }

    private func doneContent(url: URL) -> some View {
        VStack(spacing: Theme.Spacing.md) {
            Text(QreataL10n.tr("export.done"))
                .font(.headline)
            Button(QreataL10n.tr("export.showInFinder")) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            .buttonStyle(.qreataPrimary)
            driveSection(url: url)
            Button(QreataL10n.tr("cloud.upload")) { showCloud = true }
                .buttonStyle(.qreataSecondary)
                .sheet(isPresented: $showCloud) { QreataCloudSheet(file: url) }
            Button(QreataL10n.tr("export.close")) { viewModel.dismiss() }
                .buttonStyle(.qreataSecondary)
        }
        .onChange(of: driveController.upload) { _, newValue in
            if case .done(let link) = newValue {
                copyLinkToPasteboard(link)
            }
        }
    }

    @ViewBuilder
    private func driveSection(url: URL) -> some View {
        switch driveController.upload {
        case .none:
            if case .connected = driveController.connectionState {
                Button(QreataL10n.tr("export.uploadDrive")) {
                    startUpload(url: url)
                }
                .buttonStyle(.qreataSecondary)
            } else {
                VStack(spacing: Theme.Spacing.sm) {
                    Text(QreataL10n.tr("export.connectDrive"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button(QreataL10n.tr("export.openSettings")) {
                        dismiss()
                        onOpenDriveSettings()
                    }
                    .buttonStyle(.qreataSecondary)
                }
            }
        case .running(let fraction):
            VStack(spacing: Theme.Spacing.sm) {
                QreataProgressBar(title: QreataL10n.tr("export.uploadDrive"), progress: fraction)
                Button(QreataL10n.tr("settings.cancel")) {
                    uploadTask?.cancel()
                }
                .buttonStyle(.qreataSecondary)
            }
        case .done(let link):
            VStack(spacing: Theme.Spacing.sm) {
                Text(linkCopied ? QreataL10n.tr("export.linkCopied") : QreataL10n.tr("export.uploadedDrive"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Button(QreataL10n.tr("export.open")) {
                    if let driveURL = URL(string: link) {
                        NSWorkspace.shared.open(driveURL)
                    }
                }
                .buttonStyle(.qreataSecondary)
            }
        case .failed(let message):
            VStack(spacing: Theme.Spacing.sm) {
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.danger)
                    .multilineTextAlignment(.center)
                Button(QreataL10n.tr("export.retry")) {
                    startUpload(url: url)
                }
                .buttonStyle(.qreataSecondary)
            }
        }
    }

    private func startUpload(url: URL) {
        linkCopied = false
        uploadTask = Task {
            await driveController.uploadFile(at: url, name: url.lastPathComponent)
        }
    }

    private func copyLinkToPasteboard(_ link: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(link, forType: .string)
        linkCopied = true
    }

    private func failedContent(message: String) -> some View {
        VStack(spacing: Theme.Spacing.md) {
            Text(message)
                .multilineTextAlignment(.center)
            Button(QreataL10n.tr("export.close")) { viewModel.dismiss() }
                .buttonStyle(.qreataSecondary)
        }
    }
}
