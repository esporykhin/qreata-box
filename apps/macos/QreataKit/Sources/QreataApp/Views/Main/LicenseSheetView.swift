import AppKit
import Licensing
import SwiftUI

/// Sheet for entering/activating a license key — reached from the trial pill, the gated
/// «Записать»/export actions, and Settings' «Лицензия» tab's «Ввести ключ…» button. Shows
/// a plain key-entry form while trialing/expired, and a success plate once licensed.
struct LicenseSheetView: View {
    @ObservedObject var controller: LicenseController

    @State private var keyText: String = ""
    @State private var errorMessage: String?
    @State private var isActivating = false
    @FocusState private var keyFieldFocused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if case .licensed(let email) = controller.state {
                successContent(email: email)
            } else {
                activationContent
            }
        }
        .padding(Theme.Spacing.lg)
        .frame(width: 460)
        .onAppear { controller.refresh() }
        .overlay(alignment: .topTrailing) { closeButton }
        // Esc doesn't dismiss a SwiftUI sheet on macOS by default — `onExitCommand` is the
        // hook that actually fires on the Escape key, so this (plus the X below) is what
        // makes sure this sheet can never leave the user stuck the way the old
        // `AboutSheetView` modal did (no close affordance at all).
        .onExitCommand { dismiss() }
    }

    private var closeButton: some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .semibold))
        }
        .buttonStyle(.qreataCircularSecondary)
        .padding(Theme.Spacing.sm)
        .help(QreataL10n.tr("launcher.close"))
    }

    private var activationContent: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            Text(QreataL10n.tr("license.title"))
                .font(.system(size: 15, weight: .semibold))

            Text(statusText)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            keyField

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.danger)
            }

            HStack {
                Spacer()

                Button(QreataL10n.tr("license.buy")) {
                    NSWorkspace.shared.open(URL(string: "https://qreata.ru/buy")!)
                }
                .buttonStyle(.qreataSecondary)
                .fixedSize()

                Button(QreataL10n.tr("license.activate")) {
                    activate()
                }
                .buttonStyle(.qreataPrimary)
                .fixedSize()
                .disabled(trimmedKey.isEmpty || isActivating)
            }
        }
    }

    /// Rounded, bordered key-entry field — a real card with a placeholder, not a bare
    /// `TextEditor` sitting in whitespace. Border tints to the accent color while
    /// focused; the placeholder overlay only shows while `keyText` is empty.
    private var keyField: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $keyText)
                .font(.system(size: 12, design: .monospaced))
                .scrollContentBackground(.hidden)
                .focused($keyFieldFocused)
                .padding(10)
                .frame(minHeight: 84)
                .background(Theme.Light.surface)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                        .strokeBorder(keyFieldFocused ? Theme.accent : Theme.Light.line,
                                      lineWidth: keyFieldFocused ? 1.5 : 1)
                )

            if keyText.isEmpty {
                Text(QreataL10n.tr("license.pasteKey"))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Theme.Light.textMuted)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 18)
                    .allowsHitTesting(false)
            }
        }
    }

    private func successContent(email: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            Text(QreataL10n.tr("license.title"))
                .font(.system(size: 15, weight: .semibold))

            Text(QreataL10n.format("license.activeAs", email))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(Theme.Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.Light.surface)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))

            Button(QreataL10n.tr("settings.done")) {
                dismiss()
            }
            .buttonStyle(.qreataPrimary)
            .fixedSize()
        }
    }

    private var trimmedKey: String {
        keyText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var statusText: String {
        switch controller.state {
        case .trial(let daysLeft):
            return QreataL10n.format("license.trialDaysRemaining", daysLeft)
        case .expired:
            return QreataL10n.tr("license.trialExpiredContinue")
        case .licensed:
            return ""
        }
    }

    private func activate() {
        isActivating = true
        Task {
            errorMessage = await controller.activateOnline(key: trimmedKey)
            isActivating = false
        }
    }
}
