import AppKit
import SwiftUI

/// Opens/reuses standard `NSWindow`s hosting `EditorWindowLoaderView`, one per project
/// URL — the direct-AppKit replacement for the old `WindowGroup("Редактор", for:
/// URL.self)` scene + `\.openWindow` environment action. That scene-based approach relied
/// on the launcher being hosted inside a SwiftUI `Scene` (the old `MenuBarExtra`) to
/// supply `\.openWindow`; the standalone launcher `NSPanel` isn't part of any `Scene`, so
/// there's no `\.openWindow` to call there anymore. Opening the window directly here
/// works from anywhere — SwiftUI views, AppKit controllers (the camera bubble's hover
/// pill, the launcher panel) — with no environment plumbing required.
///
/// Reuses an already-open window for the same project URL (brings it to front) rather
/// than opening a second one, and drops its reference once the window closes so repeat
/// opens of the same project don't leak `NSWindow`s.
///
/// `Live`-ish/AppKit controller: excluded from the coverage gate via the `Views` path
/// segment (see `scripts/check-coverage.sh`), same rationale as every other AppKit
/// controller in this directory.
@MainActor
final class EditorWindowManager: NSObject, NSWindowDelegate {
    private var windows: [URL: NSWindow] = [:]

    func open(projectURL: URL) {
        if let existing = windows[projectURL] {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let visibleFrame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? CGRect(origin: .zero, size: EditorWindowGeometry.idealMaximum)
        let window = NSWindow(contentRect: EditorWindowGeometry.contentRect(forVisibleFrame: visibleFrame),
                               styleMask: [.titled, .closable, .miniaturizable, .resizable],
                               backing: .buffered,
                               defer: false)
        window.title = "Редактор"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentMinSize = EditorWindowGeometry.minimumSize
        window.contentView = NSHostingView(rootView: EditorWindowLoaderView(projectURL: projectURL))

        windows[projectURL] = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        windows = windows.filter { $0.value !== window }
    }
}
