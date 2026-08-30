import SwiftUI

/// First dashboard row for the library. Each metric is a standalone component so more
/// analytics can be added without turning `LibraryScreenView` into a monolith.
struct LibraryDashboardView: View {
    let statistics: LibraryStatistics

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            LibraryMetricCard(
                icon: "video.fill",
                title: QreataL10n.tr("library.dashboardRecordings"),
                value: String(statistics.recordingCount)
            )
            LibraryMetricCard(
                icon: "internaldrive.fill",
                title: QreataL10n.tr("library.dashboardStorage"),
                value: RecordingsLibrary.formattedFileSize(statistics.totalSizeBytes)
            )
            LibraryMetricCard(
                icon: "clock.fill",
                title: QreataL10n.tr("library.dashboardDuration"),
                value: RecordingsLibrary.formattedDuration(statistics.totalDurationSeconds)
            )
        }
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.bottom, Theme.Spacing.md)
    }
}

private struct LibraryMetricCard: View {
    let icon: String
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 32, height: 32)
                .background(Theme.Light.accentSoft)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.Light.textPrimary)
                    .monospacedDigit()
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.Light.textMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 62)
        .background(Theme.Light.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                .strokeBorder(Theme.Light.line, lineWidth: 1)
        )
    }
}
