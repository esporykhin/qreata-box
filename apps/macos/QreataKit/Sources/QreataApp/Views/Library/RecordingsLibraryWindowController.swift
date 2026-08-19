import AppKit
import SwiftUI

/// Keeps one reusable library window alive for the app session. The view reloads on each
/// activation, so reopening this window is inexpensive and always shows fresh projects.
@MainActor
final class RecordingsLibraryWindowController: NSObject, NSWindowDelegate {
    private let directory: URL
    private let editorWindowManager: EditorWindowManager
    private var window: NSWindow?

    /// Shows the launcher window. Assigned by `AppDelegate` after the launcher controller
    /// is constructed — this controller is created first, so the closure can't be supplied
    /// at `init` time.
    var onRecordNew: () -> Void = {}

    init(directory: URL, editorWindowManager: EditorWindowManager) {
        self.directory = directory
        self.editorWindowManager = editorWindowManager
    }

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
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
        window.contentView = NSHostingView(
            rootView: RecordingsLibraryView(
                directory: directory,
                onOpen: { [weak self] projectURL in
                    self?.editorWindowManager.open(projectURL: projectURL)
                },
                onRecordNew: { [weak self] in
                    self?.onRecordNew()
                }
            )
        )
        window.center()
        return window
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}
