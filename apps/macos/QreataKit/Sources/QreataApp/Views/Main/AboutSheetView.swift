import AppKit
import SwiftUI

/// «О программе Qreata» sheet — ports `AboutWindowController`'s `AboutView` content
/// verbatim (app icon, name, version, one-line description, marketing link) now that About
/// is a sheet over the main window instead of its own `NSWindow`.
struct AboutSheetView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                .resizable()
                .frame(width: 96, height: 96)

            Text("Qreata")
                .font(.system(size: 18, weight: .semibold))

            Text("Версия \(Self.versionString)")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            Text("Запись и монтаж экранных видео")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Link("qreata.ru", destination: URL(string: "https://qreata.ru")!)
                .font(.system(size: 12))

            Spacer(minLength: 0)

            Text("© 2026 Qreata")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
        .padding(Theme.Spacing.lg)
        .frame(width: 320, height: 360)
    }

    private static var versionString: String {
        let shortVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        let buildVersion = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        guard let buildVersion, !buildVersion.isEmpty else { return shortVersion }
        return "\(shortVersion) (\(buildVersion))"
    }
}
