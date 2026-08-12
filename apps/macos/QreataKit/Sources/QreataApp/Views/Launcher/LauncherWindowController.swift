import AppKit
import SwiftUI

/// Standalone, freely-draggable launcher window (Loom-style) — replaces the old
/// `MenuBarExtra(.window)` popover, which stayed pinned directly under the menu-bar icon
/// and closed the instant it lost focus. This is a real `NSPanel`: it can be dragged
/// anywhere on screen, stays up across space/app switches (`.canJoinAllSpaces`), and
/// floats above normal windows (`.floating`) without ever stealing focus away from
/// whatever the user is doing when it's just sitting there (`hidesOnDeactivate = false`
/// keeps it visible even when Qreata itself isn't the frontmost app).
///
/// Toggled by `StatusItemController`'s status-bar button — one click shows+activates,
/// another hides. Position persists across launches (`UserDefaults` key
/// `"launcherWindowFrame"`), so the window reopens wherever the user last left it.
///
/// `Live`-ish/AppKit controller: excluded from the coverage gate via the `Views` path
/// segment (see `scripts/check-coverage.sh`'s `-ignore-filename-regex`) — this is a thin
/// AppKit window-lifecycle wrapper with no fake seam worth unit testing, same rationale
/// as `CameraPreviewWindowController`.
@MainActor
final class LauncherWindowController: NSObject, NSWindowDelegate {
    private static let defaultSize = NSSize(width: 320, height: 560)
    private static let frameDefaultsKey = "launcherWindowFrame"
    private static let cornerRadius: CGFloat = 16

    private var panel: NSPanel?
    private let viewModel: RecorderViewModel
    private let cameraFrameMulticast: Multicast<CVPixelBuffer>

    init(viewModel: RecorderViewModel, cameraFrameMulticast: Multicast<CVPixelBuffer>) {
        self.viewModel = viewModel
        self.cameraFrameMulticast = cameraFrameMulticast
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    /// Toggles the window: shows+activates when hidden, hides when currently shown. The
    /// single entry point `StatusItemController`'s button action calls.
    func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        restoreOrDefaultPosition(panel)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.defaultSize),
                             styleMask: [.titled, .fullSizeContentView, .closable, .resizable],
                             backing: .buffered,
                             defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.minSize = NSSize(width: 280, height: 420)
        panel.delegate = self

        let container = RoundedCornerHostingView(
            rootView: LauncherView(viewModel: viewModel, cameraFrameMulticast: cameraFrameMulticast))
        container.wantsLayer = true
        container.layer?.cornerRadius = Self.cornerRadius
        container.layer?.masksToBounds = true
        panel.contentView = container

        return panel
    }

    /// First run (no saved frame yet) or the saved frame no longer lands anywhere reachable
    /// (external display disconnected, resolution/arrangement changed since last quit): near
    /// the top-right of the main screen, close to where the menu-bar icon that opens it
    /// lives. Otherwise restores the saved frame, clamped fully onto whichever currently-
    /// connected screen it overlaps — see `LauncherWindowPlacement.resolve`'s doc comment for
    /// the off-screen-strand bug this guards against.
    private func restoreOrDefaultPosition(_ panel: NSPanel) {
        let saved = UserDefaults.standard.string(forKey: Self.frameDefaultsKey)
            .map(NSRectFromString)
            .flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil }
        let resolved = LauncherWindowPlacement.resolve(
            saved: saved,
            screens: NSScreen.screens.map(\.visibleFrame),
            defaultFor: Self.defaultRect(on: NSScreen.main))
        panel.setFrame(resolved, display: false)
    }

    private static func defaultRect(on screen: NSScreen?) -> NSRect {
        guard let screenFrame = screen?.visibleFrame else {
            return NSRect(origin: .zero, size: Self.defaultSize)
        }
        let origin = NSPoint(x: screenFrame.maxX - Self.defaultSize.width - 24,
                              y: screenFrame.maxY - Self.defaultSize.height - 40)
        return NSRect(origin: origin, size: Self.defaultSize)
    }

    private func persistFrame() {
        guard let panel else { return }
        UserDefaults.standard.set(NSStringFromRect(panel.frame), forKey: Self.frameDefaultsKey)
    }

    func windowDidMove(_ notification: Notification) { persistFrame() }
    func windowDidResize(_ notification: Notification) { persistFrame() }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // The window has no visible close control (hidden above) — this only guards
        // against Cmd+W or a programmatic close request, in which case "close" means
        // "hide", matching every other way of dismissing this window.
        hide()
        return false
    }
}

/// Content-view wrapper for the launcher panel — an `NSHostingView` that also owns the
/// rounded-corner layer clipping (`LauncherWindowController.makePanel` sets
/// `layer.cornerRadius`/`masksToBounds` on this view directly), so the SwiftUI content
/// underneath doesn't need to know it's living inside a custom-shaped window.
private final class RoundedCornerHostingView<Content: View>: NSHostingView<Content> {
    override func layout() {
        super.layout()
        layer?.cornerRadius = 16
    }
}
