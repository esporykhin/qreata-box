import Licensing
import SwiftUI

/// The main window's persistent top bar. Shows the «Qreata» wordmark on the library and
/// record screens; switches to a «← Библиотека» back button plus the project title while
/// in the editor. On the library/record screens the right side carries the trial pill
/// (hidden once licensed; tapping it opens the license sheet) and the «Записать» button.
/// In the editor, both of those are hidden and replaced with undo/redo + «Экспорт» —
/// `EditorToolbar`'s former contents, merged in here — driven by
/// `model.editorViewModel`/`model.editorExportViewModel` (published by `EditorWindowView`
/// once its project finishes loading; see `MainWindowModel`'s doc comment for why this
/// view doesn't own either view model directly). Export license gating
/// (`editorCheckExportAllowed`/`editorOnExportBlocked`) is unchanged — still re-checked
/// at tap time, not trusted from a cached bool.
struct MainTopBar: View {
    @ObservedObject var model: MainWindowModel
    @ObservedObject var licenseController: LicenseController
    /// `false` when `MainSidebar` is visible — the wordmark now lives there, and the
    /// trial pill moved into the sidebar's footer license row.
    var showWordmark: Bool = true

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            leading
            Spacer()
            trailing
        }
        .padding(.horizontal, Theme.Spacing.lg)
        .frame(height: 64)
        .background(Theme.Light.background)
    }

    @ViewBuilder
    private var leading: some View {
        if case .editor(let url) = model.screen {
            Button {
                model.go(to: .library)
            } label: {
                Text("← " + QreataL10n.tr("editor.backToLibrary"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.Light.textPrimary.opacity(0.85))
            }
            .buttonStyle(.plain)
            .pointingCursor()

            Text(RecordingsLibrary.displayTitle(for: url))
                .lineLimit(1)
                .truncationMode(.middle)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(Theme.Light.textMuted)
        } else if showWordmark {
            Text("Qreata")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.Light.textPrimary)
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if case .editor = model.screen {
            editorControls
        } else {
            // Trial pill moved into `MainSidebar`'s footer license row once the sidebar
            // is visible — only shown here when the sidebar is hidden.
            if showWordmark {
                trialPill
            }
            recordButton
        }
    }

    // MARK: - Editor mode: undo/redo + Экспорт (moved from `EditorToolbar`)

    @ViewBuilder
    private var editorControls: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Button {
                model.editorViewModel?.undo()
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .buttonStyle(CircularSecondaryButtonStyle(diameter: 32))
            .disabled(!(model.editorViewModel?.canUndo ?? false))
            .help(QreataL10n.tr("editor.undo"))
            .accessibilityLabel(QreataL10n.tr("editor.undo"))

            Button {
                model.editorViewModel?.redo()
            } label: {
                Image(systemName: "arrow.uturn.forward")
            }
            .buttonStyle(CircularSecondaryButtonStyle(diameter: 32))
            .disabled(!(model.editorViewModel?.canRedo ?? false))
            .help(QreataL10n.tr("editor.redo"))
            .accessibilityLabel(QreataL10n.tr("editor.redo"))

            Button {
                model.editorOnAddClip()
            } label: {
                Label(QreataL10n.tr("editor.addClip"), systemImage: "plus.circle")
            }
            .buttonStyle(.qreataSecondary)
            .fixedSize()
            .disabled(isEditorExporting || model.editorViewModel == nil)
            .help(QreataL10n.tr("editor.addClipHint"))

            Button {
                guard let exportViewModel = model.editorExportViewModel else { return }
                if model.editorCheckExportAllowed() {
                    Task { await exportViewModel.start() }
                } else {
                    model.editorOnExportBlocked()
                }
            } label: {
                Text(QreataL10n.tr("editor.export"))
            }
            .buttonStyle(.qreataPrimary)
            .fixedSize()
            .disabled(isEditorExporting || model.editorExportViewModel == nil)
        }
    }

    private var isEditorExporting: Bool {
        if case .exporting = model.editorExportViewModel?.phase { return true }
        return false
    }

    /// Trial-status capsule — hidden once licensed. Amber-tinted while expiring soon or
    /// expired so it reads as a warning; tapping it always opens the license sheet.
    @ViewBuilder
    private var trialPill: some View {
        if let text = licenseController.trialBadgeText {
            Button {
                model.sheet = .license
            } label: {
                Text(text)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isTrialWarning ? Theme.amber : Theme.Light.textMuted)
                    .padding(.horizontal, Theme.Spacing.sm)
                    .padding(.vertical, 4)
                    .background(
                        Capsule().stroke(isTrialWarning ? Theme.amber.opacity(0.5) : Theme.Light.line, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .pointingCursor()
        }
    }

    /// Expired, or 2 days or fewer left, reads as a warning.
    private var isTrialWarning: Bool {
        if case .expired = licenseController.state { return true }
        if case .trial(let daysLeft) = licenseController.state { return daysLeft <= 2 }
        return false
    }

    private var recordButton: some View {
        Button {
            if licenseController.gateAllowed() {
                model.go(to: .record)
            } else {
                model.sheet = .license
            }
        } label: {
            Text(QreataL10n.tr("launcher.record"))
        }
        .buttonStyle(.qreataRecord)
    }
}
