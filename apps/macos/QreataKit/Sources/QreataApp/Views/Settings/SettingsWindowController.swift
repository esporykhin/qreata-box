import AppKit
import SwiftUI

/// One reusable «Настройки» window for the app session — `show(tab:)` creates it lazily on
/// first use and simply re-fronts it (rebuilding its `SettingsView` so it reflects whatever
/// `AppSettings` currently holds) on every later call.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let settings: AppSettings
    private let onDirectoryChange: (URL?) -> Void
    private var window: NSWindow?

    init(settings: AppSettings, onDirectoryChange: @escaping (URL?) -> Void = { _ in }) {
        self.settings = settings
        self.onDirectoryChange = onDirectoryChange
    }

    func show(tab: SettingsTab = .general) {
        let window = self.window ?? makeWindow()
        self.window = window
        window.contentView = NSHostingView(
            rootView: SettingsView(settings: settings, initialTab: tab, onDirectoryChange: onDirectoryChange)
        )
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 450, height: 260),
                              styleMask: [.titled, .closable],
                              backing: .buffered,
                              defer: false)
        window.title = "Настройки"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setContentSize(NSSize(width: 450, height: 260))
        window.center()
        return window
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}
