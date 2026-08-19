import AppKit
import SwiftUI

/// One reusable «О программе» window for the app session — `show()` creates it lazily on
/// first use and simply re-fronts it on every later call. Mirrors `SettingsWindowController`'s
/// lazy-create-then-front pattern.
@MainActor
final class AboutWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 360),
                              styleMask: [.titled, .closable],
                              backing: .buffered,
                              defer: false)
        window.title = "О программе Qreata"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: AboutView())
        window.setContentSize(NSSize(width: 320, height: 360))
        window.styleMask.remove(.resizable)
        window.center()
        return window
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}

/// Content of the «О программе» window: app icon, name, version, one-line description, and
/// a link to the marketing site.
private struct AboutView: View {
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
        .padding(24)
        .frame(width: 320, height: 360)
    }

    private static var versionString: String {
        let shortVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        let buildVersion = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        guard let buildVersion, !buildVersion.isEmpty else { return shortVersion }
        return "\(shortVersion) (\(buildVersion))"
    }
}
