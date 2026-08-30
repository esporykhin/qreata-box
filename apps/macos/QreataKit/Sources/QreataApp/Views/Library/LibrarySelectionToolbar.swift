import SwiftUI

struct LibrarySelectionToolbar: View {
    let selectedCount: Int
    let totalCount: Int
    let onSelectAll: () -> Void
    let onClear: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Text(QreataL10n.format("library.selectedCount", selectedCount))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.Light.textPrimary)

            Button(selectedCount == totalCount
                   ? QreataL10n.tr("library.clearSelection")
                   : QreataL10n.tr("library.selectAll")) {
                selectedCount == totalCount ? onClear() : onSelectAll()
            }
            .buttonStyle(.qreataCompact)

            Spacer()

            Button(action: onDelete) {
                Label(QreataL10n.tr("library.deleteSelected"), systemImage: "trash")
            }
            .buttonStyle(.qreataPrimary(tint: Theme.Light.danger))
            .fixedSize()
            .disabled(selectedCount == 0)
        }
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.bottom, Theme.Spacing.md)
    }
}
