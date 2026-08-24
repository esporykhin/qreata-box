import SwiftUI

/// Shared page chrome for the sidebar-driven content screens (`SettingsScreenView`,
/// `AccountsScreenView`, `AboutScreenView`) — a scrollable, left-aligned column capped at
/// `maxContentWidth` with a 20pt semibold page title above the caller's section cards. Puts
/// every sidebar destination on one consistent "real page" layout instead of the cramped
/// fixed-size modal sheets they replace.
struct ScreenPageContainer<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    private static var maxContentWidth: CGFloat { 640 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                Text(title)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.Light.textPrimary)

                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    content
                }
            }
            .frame(maxWidth: Self.maxContentWidth, alignment: .leading)
            .padding(Theme.Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.Light.background)
    }
}

/// A flat white card with a small uppercase-free section title above its content — the
/// "web-flat card" building block every sidebar screen's sections use.
struct ScreenSectionCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.Light.textPrimary)
            content
        }
        .padding(Theme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Light.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(Theme.Light.line, lineWidth: 1)
        )
    }
}
