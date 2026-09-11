import AppKit
import Licensing
import SwiftUI

/// A destination in the sidebar's nav section. Only `.recordings` exists today, but this
/// stays a small enum (not a single hardcoded row) so a future destination — e.g. drafts,
/// trash — can be added without restructuring the sidebar.
enum SidebarItem: CaseIterable, Identifiable {
    case recordings

    var id: Self { self }

    var title: String {
        switch self {
        case .recordings: return QreataL10n.tr("library.myRecordings")
        }
    }

    var icon: String {
        switch self {
        case .recordings: return "square.stack"
        }
    }
}

/// Persistent left sidebar for the main window (Tella-style) — «Qreata» wordmark, the
/// recordings nav destination, and an account/settings/license footer. Visible on the
/// `.library`/`.record` screens; hidden entirely while `.editor` is active so the editor
/// stays full-bleed with its own «← Библиотека» back affordance (see `MainWindowView`).
struct MainSidebar: View {
    @ObservedObject var model: MainWindowModel
    @ObservedObject var licenseController: LicenseController
    var compact = false

    static let width: CGFloat = 224

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.top, Theme.Spacing.lg)
                .padding(.bottom, Theme.Spacing.lg)

            nav
                .padding(.horizontal, Theme.Spacing.sm)

            Spacer(minLength: Theme.Spacing.md)

            footer
                .padding(.horizontal, Theme.Spacing.sm)
                .padding(.bottom, Theme.Spacing.md)
        }
        .frame(width: compact ? 184 : Self.width)
        .frame(maxHeight: .infinity)
        .background(Theme.Light.sidebar)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Theme.Light.line)
                .frame(width: 1)
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: Theme.Spacing.sm) {
            if let icon = NSApp.applicationIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            Text("Qreata")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Theme.Light.textPrimary)
        }
    }

    // MARK: - Nav

    private var nav: some View {
        VStack(spacing: 2) {
            ForEach(SidebarItem.allCases) { item in
                navRow(item)
            }
        }
    }

    private func navRow(_ item: SidebarItem) -> some View {
        let isActive = isActive(item)
        return Button {
            select(item)
        } label: {
            HStack(spacing: Theme.Spacing.sm) {
                Image(systemName: item.icon)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 16)
                Text(item.title)
                    .font(.system(size: 13, weight: .medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.Light.textPrimary)
            .padding(.horizontal, Theme.Spacing.sm)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(isActive ? Theme.Light.accentSoft : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        }
        .buttonStyle(SidebarButtonStyle())
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .pointingCursor()
    }

    private func isActive(_ item: SidebarItem) -> Bool {
        switch item {
        case .recordings:
            if case .library = model.screen { return true }
            return false
        }
    }

    private func select(_ item: SidebarItem) {
        switch item {
        case .recordings:
            model.go(to: .library)
        }
    }

    // MARK: - Footer

    private var footer: some View {
        VStack(spacing: 2) {
            footerRow(title: QreataL10n.tr("sidebar.accounts"), icon: "person.crop.circle", isActive: isScreenActive(.accounts)) {
                model.openSettingsAccountsTab()
            }
            footerRow(title: QreataL10n.tr("settings.title"), icon: "slider.horizontal.3", isActive: isScreenActive(.settings)) {
                model.openSettings()
            }
            footerRow(title: QreataL10n.tr("sidebar.about"), icon: "info.circle", isActive: isScreenActive(.about)) {
                model.go(to: .about)
            }
            licenseRow
        }
    }

    private func isScreenActive(_ screen: MainScreen) -> Bool {
        model.screen == screen
    }

    private func footerRow(title: String, icon: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isActive ? Theme.Light.accentDark : Theme.Light.textSecondary)
                .padding(.horizontal, Theme.Spacing.sm)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(isActive ? Theme.Light.accentSoft : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        }
        .buttonStyle(SidebarButtonStyle())
        .pointingCursor()
    }

    @ViewBuilder
    private var licenseRow: some View {
        switch licenseController.state {
        case .licensed:
            HStack(spacing: 6) {
                dot(Theme.Light.ok)
                Text(QreataL10n.tr("settings.licenseActive"))
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Theme.Light.textMuted)
            }
            .padding(.horizontal, Theme.Spacing.sm)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
        case .trial:
            licenseButtonRow(color: Theme.amber, text: licenseController.trialBadgeText ?? QreataL10n.tr("settings.trial"))
        case .expired:
            licenseButtonRow(color: Theme.Light.danger, text: QreataL10n.tr("settings.trialExpired"))
        }
    }

    private func licenseButtonRow(color: Color, text: String) -> some View {
        Button {
            model.sheet = .license
        } label: {
            HStack(spacing: 6) {
                dot(color)
                Text(text)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Theme.Light.textMuted)
            }
            .padding(.horizontal, Theme.Spacing.sm)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(SidebarButtonStyle())
        .pointingCursor()
    }

    private func dot(_ color: Color) -> some View {
        Circle()
            .fill(color)
            .frame(width: 6, height: 6)
    }
}

private struct SidebarButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(isHovered || configuration.isPressed ? Theme.Light.textPrimary.opacity(0.05) : .clear)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control))
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}
