import AppKit
import SwiftUI

/// Keeps one reusable library window alive for the app session. The view reloads on each
/// activation, so reopening this window is inexpensive and always shows fresh projects.
@MainActor
final class RecordingsLibraryWindowController: NSObject, NSWindowDelegate {
    private let directoryProvider: () -> URL
    private let editorWindowManager: EditorWindowManager
    private var window: NSWindow?

    /// Shows the launcher window. Assigned by `AppDelegate` after the launcher controller
    /// is constructed — this controller is created first, so the closure can't be supplied
    /// at `init` time.
    var onRecordNew: () -> Void = {}

    /// Whether the library window is currently on screen. Lets callers (e.g. a recordings
    /// folder change from Settings) decide whether to refresh the window in place without
    /// forcing it open when it's closed.
    var isWindowVisible: Bool { window?.isVisible ?? false }

    init(directoryProvider: @escaping () -> URL, editorWindowManager: EditorWindowManager) {
        self.directoryProvider = directoryProvider
        self.editorWindowManager = editorWindowManager
    }

    /// Re-reads `directoryProvider()` on every call — cheap enough (the settings window is
    /// the only thing that ever changes it) to just rebuild the hosted `RecordingsLibraryView`
    /// with the current directory rather than tracking whether it changed since last shown.
    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        window.contentView = NSHostingView(
            rootView: RecordingsLibraryView(
                directory: directoryProvider(),
                onOpen: { [weak self] projectURL in
                    self?.editorWindowManager.open(projectURL: projectURL)
                },
                onRecordNew: { [weak self] in
                    self?.onRecordNew()
                }
            )
        )
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 480),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered,
                              defer: false)
        window.title = "Мои записи"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.minSize = NSSize(width: 560, height: 380)
        window.center()
        return window
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}
