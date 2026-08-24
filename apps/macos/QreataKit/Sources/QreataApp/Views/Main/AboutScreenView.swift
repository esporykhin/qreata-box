import AppKit
import SwiftUI

/// «О программе» sidebar screen — icon, name, version, description, marketing link,
/// copyright. Ports `AboutSheetView`'s content (deleted) onto the sidebar-driven screen
/// layout: unlike that modal, this screen can never leave the user stuck with no way to
/// close it — leaving is just clicking another sidebar row.
struct AboutScreenView: View {
    var body: some View {
        ScreenPageContainer(title: "О программе") {
            ScreenSectionCard(title: "Qreata") {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    HStack(spacing: Theme.Spacing.md) {
                        Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                            .resizable()
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Qreata")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Theme.Light.textPrimary)
                            Text("Версия \(Self.versionString)")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.Light.textMuted)
                        }
                    }

                    Theme.Light.separator

                    Text("Запись и монтаж экранных видео")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.Light.textMuted)

                    Link("qreata.ru", destination: URL(string: "https://qreata.ru")!)
                        .font(.system(size: 13))

                    Text("© 2026 Qreata")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.Light.textMuted.opacity(0.7))
                }
            }
        }
    }

    private static var versionString: String {
        let shortVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        let buildVersion = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        guard let buildVersion, !buildVersion.isEmpty else { return shortVersion }
        return "\(shortVersion) (\(buildVersion))"
    }
}
