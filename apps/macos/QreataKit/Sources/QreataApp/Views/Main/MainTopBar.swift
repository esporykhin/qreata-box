import Licensing
import SwiftUI

/// The main window's persistent top bar. Shows the «Qreata» wordmark on the library and
/// record screens; switches to a «← Библиотека» back button plus the project title while
/// in the editor. The right side carries the trial pill (hidden once licensed; tapping it
/// opens the license sheet) and the «Записать» button, which jumps to `.record` unless the
/// trial has expired, in which case it opens the license sheet instead.
struct MainTopBar: View {
    @ObservedObject var model: MainWindowModel
    @ObservedObject var licenseController: LicenseController

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            leading
            Spacer()
            trialPill
            recordButton
        }
        .padding(.horizontal, Theme.Spacing.lg)
        .frame(height: 52)
        .background(Theme.Light.background)
    }

    @ViewBuilder
    private var leading: some View {
        if case .editor(let url) = model.screen {
            Button {
                model.go(to: .library)
            } label: {
                Text("← Библиотека")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.Light.textPrimary.opacity(0.85))
            }
            .buttonStyle(.plain)

            Text(RecordingsLibrary.displayTitle(for: url))
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(Theme.Light.textMuted)
        } else {
            Text("Qreata")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.Light.textPrimary)
        }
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
            Text("Записать")
        }
        .buttonStyle(.qreataRecord)
    }
}
