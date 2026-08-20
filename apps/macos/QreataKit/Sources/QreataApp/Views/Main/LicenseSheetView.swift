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
        .frame(width: 360)
        .onAppear { controller.refresh() }
    }

    private var activationContent: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            Text("Лицензия Qreata")
                .font(.system(size: 15, weight: .semibold))

            Text(statusText)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            TextEditor(text: $keyText)
                .font(.system(size: 12, design: .monospaced))
                .scrollContentBackground(.hidden)
                .frame(height: 90)
                .padding(6)
                .background(Theme.Light.background)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.danger)
            }

            HStack {
                Button("Купить Qreata") {
                    NSWorkspace.shared.open(URL(string: "https://qreata.ru/buy")!)
                }
                .buttonStyle(.qreataSecondary)
                .fixedSize()

                Spacer()

                Button("Активировать") {
                    activate()
                }
                .buttonStyle(.qreataPrimary)
                .fixedSize()
                .disabled(trimmedKey.isEmpty)
            }
        }
    }

    private func successContent(email: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            Text("Лицензия Qreata")
                .font(.system(size: 15, weight: .semibold))

            Text("Лицензия активна: \(email)")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(Theme.Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.Light.background)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))

            Button("Готово") {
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
            return "Триал: осталось \(daysLeft) дн. Введите ключ лицензии, чтобы снять ограничения."
        case .expired:
            return "Триал истёк. Введите ключ лицензии, чтобы продолжить."
        case .licensed:
            return ""
        }
    }

    private func activate() {
        errorMessage = controller.activate(key: trimmedKey)
    }
}
