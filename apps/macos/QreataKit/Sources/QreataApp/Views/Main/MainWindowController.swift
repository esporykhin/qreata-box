import AppKit
import SwiftUI

/// Owns the single main window — the app's primary launch surface. Hosts `MainWindowView`,
/// which switches between the library, record, and editor screens in place via
/// `MainWindowModel` rather than opening separate `NSWindow`s per screen.
///
/// `Live`-ish/AppKit controller: excluded from the coverage gate via the `Views` path
/// segment (see `scripts/check-coverage.sh`), same rationale as every other AppKit
/// controller in this directory.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    private static let frameAutosaveName = "mainWindow"
    private let window: NSWindow

    var isWindowVisible: Bool { window.isVisible }

    init<Content: View>(model: MainWindowModel, @ViewBuilder content: () -> Content) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 640),
                               styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                               backing: .buffered,
                               defer: false)
        window.minSize = NSSize(width: 1000, height: 640)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.backgroundColor = NSColor(Theme.editorBackground)
        window.appearance = NSAppearance(named: .darkAqua)
        window.setFrameAutosaveName(Self.frameAutosaveName)
        window.contentView = NSHostingView(rootView: content())
        self.window = window
        super.init()
        window.delegate = self
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func hide() {
        window.orderOut(nil)
    }
}
