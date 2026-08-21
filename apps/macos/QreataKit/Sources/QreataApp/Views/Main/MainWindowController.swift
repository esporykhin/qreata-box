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
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1320, height: 720),
                               styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                               backing: .buffered,
                               defer: false)
        // 1320×720: the editor screen's widest configuration — rail (56) + contextual
        // panel (300) + preview (flexible, ≥380 min, plus the transport row's own
        // ~600pt content minimum) + script panel (280) — needs at least this much width
        // to fit both side panels open without clipping or wrapping any control (see
        // `EditorWindowView`'s `.frame(minWidth:minHeight:)`).
        window.minSize = NSSize(width: 1320, height: 720)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.backgroundColor = NSColor(Theme.Light.background)
        window.appearance = NSAppearance(named: .aqua)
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
