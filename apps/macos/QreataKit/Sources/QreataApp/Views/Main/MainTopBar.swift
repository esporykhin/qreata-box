import SwiftUI

/// The main window's persistent top bar. Shows the «Qreata» wordmark on the library and
/// record screens; switches to a «← Библиотека» back button plus the project title while
/// in the editor. The right side carries a placeholder slot for the trial pill (wired up in
/// a later task) and the «Записать» button, which always jumps straight to `.record`.
struct MainTopBar: View {
    @ObservedObject var model: MainWindowModel

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            leading
            Spacer()
            trialPillSlot
            recordButton
        }
        .padding(.horizontal, Theme.Spacing.lg)
        .frame(height: 52)
        .background(Theme.editorBackground)
    }

    @ViewBuilder
    private var leading: some View {
        if case .editor(let url) = model.screen {
            Button {
                model.go(to: .library)
            } label: {
                Text("← Библиотека")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .buttonStyle(.plain)

            Text(url.deletingPathExtension().lastPathComponent)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(.white.opacity(0.6))
        } else {
            Text("Qreata")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
        }
    }

    /// Placeholder slot for the trial pill — populated in Task 5.
    private var trialPillSlot: some View {
        EmptyView()
    }

    private var recordButton: some View {
        Button {
            model.go(to: .record)
        } label: {
            Text("Записать")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.vertical, 6)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
        }
        .buttonStyle(.plain)
    }
}
