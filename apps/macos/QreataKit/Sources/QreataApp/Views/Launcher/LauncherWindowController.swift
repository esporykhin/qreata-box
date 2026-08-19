import AppKit
import Combine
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
/// `"launcherWindowFrame"`), so the window reopens wherever the user last left it. Shown
/// automatically once at launch (`AppDelegate`) — it's the app's primary surface, like Loom.
///
/// RECORDING: this window only ever shows onboarding/idle/error content — it hides itself
/// the moment `viewModel.phase` becomes `.recording` (see the `phaseCancellable`
/// subscription in `makePanel()`), so there is never a moment with both the settings panel
/// AND the floating camera bubble/HUD visible at once. All recording-time controls
/// (timer, pause/resume, stop, cancel, restart, background switcher) live on the bubble's
/// hover pill / the camera-off HUD pill instead (`CameraPreviewWindow.swift`).
///
/// SIZE: the launcher is a compact 360×430pt surface. Shape and size control a reactive
/// camera preview inside it as well as the recording bubble; they never resize the settings
/// panel itself.
///
/// `Live`-ish/AppKit controller: excluded from the coverage gate via the `Views` path
/// segment (see `scripts/check-coverage.sh`'s `-ignore-filename-regex`) — this is a thin
/// AppKit window-lifecycle wrapper with no fake seam worth unit testing, same rationale
/// as `CameraPreviewWindowController`.
@MainActor
final class LauncherWindowController: NSObject, NSWindowDelegate {
    private static let frameDefaultsKey = "launcherWindowFrame"
    private var panel: NSPanel?
    private var hostingView: RoundedCornerHostingView<LauncherView>?
    /// Auto-hides the panel the instant a recording actually starts (Loom-style: only the
    /// floating camera bubble/HUD stays on screen while recording — see this type's own
    /// doc comment). Subscribed once, in `makePanel()`.
    private var phaseCancellable: AnyCancellable?
    private let viewModel: RecorderViewModel
    private let onShowLibrary: () -> Void

    init(viewModel: RecorderViewModel, onShowLibrary: @escaping () -> Void = {}) {
        self.viewModel = viewModel
        self.onShowLibrary = onShowLibrary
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
        // Closing the launcher revokes the opt-in idle preview. `NSPanel.orderOut` can keep
        // its SwiftUI hierarchy alive, so this explicit state transition is the reliable
        // path that stops the physical camera and prevents it reopening on the next show.
        viewModel.cameraPreviewEnabled = false
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = LauncherPanel(contentRect: NSRect(origin: .zero, size: LauncherWindowLayout.contentSize),
                                  styleMask: [.borderless],
                                  backing: .buffered,
                                  defer: false)
        // The panel follows the flat/light design system (`Theme.Launcher`, matching
        // apps/web's globals.css) regardless of the system appearance — pinning
        // `NSAppearance` to `.aqua` here keeps every native control hosted in this window
        // (the chip menus in `LauncherIdleView` included) consistently light/dark-on-white-
        // text, whatever the user's system appearance actually is.
        panel.appearance = NSAppearance(named: .aqua)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // Approximates the design system's window shadow (`Theme.Launcher.windowShadowColor`
        // etc., "0 24px 64px rgba(15,23,42,0.10)") — AppKit's borderless-panel shadow isn't
        // parameterized like a CSS box-shadow, so the system default soft shadow is used
        // as the closest available match rather than hand-rolling a custom `CALayer` shadow
        // (which `container.layer?.masksToBounds = true` below would clip anyway).
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.minSize = LauncherWindowLayout.contentSize
        panel.maxSize = LauncherWindowLayout.contentSize
        panel.delegate = self

        let container = RoundedCornerHostingView(
            rootView: LauncherView(viewModel: viewModel,
                                   onClose: { [weak self] in self?.hide() },
                                   onShowLibrary: onShowLibrary)
        )
        container.wantsLayer = true
        container.cornerRadius = LauncherWindowLayout.cornerRadius
        container.layer?.cornerRadius = LauncherWindowLayout.cornerRadius
        container.layer?.masksToBounds = true
        panel.contentView = container
        hostingView = container

        // Loom-style: the instant a recording actually starts, the settings panel gets out
        // of the way — only the floating camera bubble (or the HUD pill when the camera is
        // off) stays on screen. `StatusItemController` separately makes sure a click on the
        // menu-bar icon WHILE recording re-surfaces the bubble/HUD instead of reopening this
        // panel, so no capability is lost.
        phaseCancellable = viewModel.$phase
            .receive(on: DispatchQueue.main)
            .sink { [weak self] phase in
                if case .recording = phase { self?.hide() }
            }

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
            .map {
                LauncherWindowLayout.frameKeepingTopLeft(
                    saved: $0,
                    targetSize: LauncherWindowLayout.contentSize
                )
            }
        let resolved = LauncherWindowPlacement.resolve(
            saved: saved,
            screens: NSScreen.screens.map(\.visibleFrame),
            defaultFor: defaultRect(on: NSScreen.main))
        panel.setFrame(resolved, display: false)
    }

    /// Default position sits near the status-item icon that opens this window: 16pt in from
    /// the right edge of the main screen's visible frame, 8pt below the menu bar.
    private func defaultRect(on screen: NSScreen?) -> NSRect {
        let size = LauncherWindowLayout.contentSize
        guard let screenFrame = screen?.visibleFrame else {
            return NSRect(origin: .zero, size: size)
        }
        let origin = NSPoint(x: screenFrame.maxX - size.width - 16,
                              y: screenFrame.maxY - size.height - 8)
        return NSRect(origin: origin, size: size)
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

private final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Content-view wrapper for the launcher panel — an `NSHostingView` that also owns the
/// rounded-corner layer clipping (`LauncherWindowController.makePanel` sets
/// `layer.cornerRadius`/`masksToBounds` on this view directly), so the SwiftUI content
/// underneath doesn't need to know it's living inside a custom-shaped window.
private final class RoundedCornerHostingView<Content: View>: NSHostingView<Content> {
    var cornerRadius: CGFloat = LauncherWindowLayout.cornerRadius

    override func layout() {
        super.layout()
        layer?.cornerRadius = cornerRadius
    }
}
