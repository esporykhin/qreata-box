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
/// RECORDING: this window only ever shows the idle/settings or error content — it hides
/// itself the moment `viewModel.phase` becomes `.recording` (see the `phaseCancellable`
/// subscription in `makePanel()`), so there is never a moment with both the settings panel
/// AND the floating camera bubble/HUD visible at once. All recording-time controls
/// (timer, pause/resume, stop, cancel, restart, background switcher) live on the bubble's
/// hover pill / the camera-off HUD pill instead (`CameraPreviewWindow.swift`).
///
/// SIZE: unlike the old fixed 320×560 panel — which clipped its own content the moment
/// the settings block grew past that height — this panel's height is entirely
/// content-driven. `hostingView` is an `NSHostingView<LauncherView>` at a fixed
/// `contentWidth` (300pt); `resizeToFitContent()` reads `hostingView.fittingSize` (SwiftUI's
/// own ideal size for that width) and applies it to the panel, keeping the panel's TOP edge
/// fixed (so it grows/shrinks downward, not around its center or top-left corner jumping).
/// It's called once synchronously right after the panel/hosting view are created (so the
/// very first `restoreOrDefaultPosition`/`show()` already use a correct height, not a
/// placeholder guess), and again — via `resizeCancellable`, subscribed to
/// `viewModel.objectWillChange` and deferred one runloop turn with `DispatchQueue.main.async`
/// so SwiftUI has actually re-laid-out the view first — every time a `@Published` recorder
/// property changes (phase switches, camera/mic toggled, camera-background kind changed:
/// exactly the state that adds or removes settings rows).
///
/// SIZE TARGET: collapsed (no accordion section open — see `LauncherIdleView`'s chip row),
/// the panel is deliberately compact, ≈300×305. Tapping a chip expands an in-app accordion
/// section BELOW the chip row inside this same window (never a system `NSMenu`/popover —
/// see `LauncherIdleView.AccordionCard`'s doc comment), which grows the panel further; that
/// expand/collapse is wrapped in `withAnimation` on the SwiftUI side (`LauncherIdleView
/// .toggleSection`) and `resizeToFitContent(preservingTop: true)` below animates the
/// AppKit-level frame change to match.
///
/// SHORT SCREENS: `resizeToFitContent()` still caps the applied height at
/// `min(screen.visibleFrame.height - screenHeightMargin, maxContentHeight)` as a hard
/// backstop against an expanded section (or some future content addition) pushing the
/// window off the bottom of an unusually short screen — the original bug report this
/// whole cap mechanism exists for.
///
/// `Live`-ish/AppKit controller: excluded from the coverage gate via the `Views` path
/// segment (see `scripts/check-coverage.sh`'s `-ignore-filename-regex`) — this is a thin
/// AppKit window-lifecycle wrapper with no fake seam worth unit testing, same rationale
/// as `CameraPreviewWindowController`.
@MainActor
final class LauncherWindowController: NSObject, NSWindowDelegate {
    /// Fixed panel width — the compact chip-based layout (see `LauncherIdleView`) is sized
    /// to fit at this width. Referenced by `LauncherView` too, so its root `.frame(width:)`
    /// and this controller's panel width can never drift apart. Target overall panel is
    /// ≈300×330 — small enough to sit unobtrusively near the status item instead of eating
    /// most of the screen.
    static let contentWidth: CGFloat = 300
    /// Only used for the panel's very first `NSPanel(contentRect:)` before any real SwiftUI
    /// layout has happened — `resizeToFitContent()` immediately replaces it with the real
    /// measured height in `makePanel()`/`show()`.
    private static let placeholderHeight: CGFloat = 330
    private static let frameDefaultsKey = "launcherWindowFrame"
    /// `Theme.Launcher.Radius.window` — kept as its own constant (rather than referencing
    /// `Theme` directly) since this file is a plain AppKit controller, not a SwiftUI view.
    /// `fileprivate` (not `private`) so `RoundedCornerHostingView`, below in this same
    /// file, can read it too.
    fileprivate static let cornerRadius: CGFloat = 28
    /// Headroom kept below the window on short screens (menu bar clearance, Dock, etc.)
    /// when capping the content-driven height.
    private static let screenHeightMargin: CGFloat = 40
    /// Hard ceiling on the applied panel height regardless of screen size. Collapsed (no
    /// accordion section open) the content sits around 305pt — well under this. Expanded
    /// (an accordion section open under the chip row — see `LauncherIdleView`), the tallest
    /// case (camera section with several devices listed plus the background swatch row) can
    /// reasonably reach into the 600s; this ceiling is sized for that, not for the collapsed
    /// case alone, since there's still no internal scrolling anywhere in this layout.
    private static let maxContentHeight: CGFloat = 640
    private static let minContentHeight: CGFloat = 260

    private var panel: NSPanel?
    private var hostingView: RoundedCornerHostingView<LauncherView>?
    private var resizeCancellable: AnyCancellable?
    /// Auto-hides the panel the instant a recording actually starts (Loom-style: only the
    /// floating camera bubble/HUD stays on screen while recording — see this type's own
    /// doc comment). Subscribed once, in `makePanel()`, alongside `resizeCancellable`.
    private var phaseCancellable: AnyCancellable?
    private let viewModel: RecorderViewModel

    init(viewModel: RecorderViewModel) {
        self.viewModel = viewModel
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
        resizeToFitContent(preservingTop: false)
        restoreOrDefaultPosition(panel)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(origin: .zero,
                                                 size: NSSize(width: Self.contentWidth, height: Self.placeholderHeight)),
                             styleMask: [.titled, .fullSizeContentView, .closable, .resizable],
                             backing: .buffered,
                             defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        // The panel follows the flat/light design system (`Theme.Launcher`, matching
        // apps/web's globals.css) regardless of the system appearance — pinning
        // `NSAppearance` to `.aqua` here keeps every native control hosted in this window
        // (the chip menus in `LauncherIdleView` included) consistently light/dark-on-white-
        // text, whatever the user's system appearance actually is.
        panel.appearance = NSAppearance(named: .aqua)
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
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
        panel.minSize = NSSize(width: Self.contentWidth, height: Self.minContentHeight)
        panel.delegate = self

        let container = RoundedCornerHostingView(rootView: LauncherView(viewModel: viewModel))
        container.wantsLayer = true
        container.layer?.cornerRadius = Self.cornerRadius
        container.layer?.masksToBounds = true
        panel.contentView = container
        hostingView = container

        // Re-measure whenever any recorder state that can change this content's height
        // changes (phase, camera/mic toggles, camera-background kind, …). Deferred one
        // runloop turn so SwiftUI has already re-laid-out `hostingView` with the new state
        // by the time `fittingSize` is read — `objectWillChange` itself fires BEFORE the
        // triggering property actually changes.
        resizeCancellable = viewModel.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.resizeToFitContent(preservingTop: true) }
            }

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

    /// Reads `hostingView.fittingSize` (SwiftUI's ideal size for `contentWidth`) and applies
    /// it to the panel, capped to fit the current screen. `preservingTop: true` keeps the
    /// panel's top edge stationary while its height changes (so it grows/shrinks downward,
    /// matching how the record button and settings card sit below the header) — used for
    /// every resize after the window is already positioned. `preservingTop: false` just
    /// applies the size without touching the origin, since `show()` repositions the whole
    /// panel right afterward via `restoreOrDefaultPosition`.
    ///
    /// Also doubles as `animate:`: `preservingTop: true` only ever runs from
    /// `resizeCancellable` (i.e. some already-visible state change, most visibly the
    /// settings-accordion expand/collapse — see `LauncherIdleView.toggleSection`, wrapped in
    /// its own `withAnimation`), so animating the AppKit-level frame change here keeps the
    /// panel's own resize visually in step with that SwiftUI animation instead of snapping
    /// while the content fades in/out. `preservingTop: false` (the very first placement in
    /// `show()`) stays instant — nothing should visibly animate into place on first open.
    private func resizeToFitContent(preservingTop: Bool) {
        guard let panel, let hostingView else { return }
        hostingView.layoutSubtreeIfNeeded()
        let fitting = hostingView.fittingSize
        let screenHeight = (panel.screen ?? NSScreen.main)?.visibleFrame.height ?? fitting.height
        let cappedHeight = max(Self.minContentHeight,
                                min(fitting.height, screenHeight - Self.screenHeightMargin, Self.maxContentHeight))
        let newSize = NSSize(width: Self.contentWidth, height: cappedHeight)

        let currentFrame = panel.frame
        guard abs(newSize.height - currentFrame.height) > 0.5 || abs(newSize.width - currentFrame.width) > 0.5 else {
            return
        }

        let origin: NSPoint
        if preservingTop {
            origin = NSPoint(x: currentFrame.minX, y: currentFrame.maxY - newSize.height)
        } else {
            origin = currentFrame.origin
        }
        panel.setFrame(NSRect(origin: origin, size: newSize), display: true, animate: preservingTop)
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
            defaultFor: defaultRect(on: NSScreen.main, currentHeight: panel.frame.height))
        panel.setFrame(resolved, display: false)
    }

    /// `currentHeight` is whatever `resizeToFitContent` just measured for the panel — using
    /// the real content-driven height here (instead of a fixed constant) keeps the default
    /// top-right placement's bottom edge from drifting off-screen on first launch.
    ///
    /// Default position sits near the status-item icon that opens this window: 16pt in from
    /// the right edge of the main screen's visible frame, 8pt below the menu bar.
    private func defaultRect(on screen: NSScreen?, currentHeight: CGFloat) -> NSRect {
        let size = NSSize(width: Self.contentWidth, height: currentHeight)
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

/// Content-view wrapper for the launcher panel — an `NSHostingView` that also owns the
/// rounded-corner layer clipping (`LauncherWindowController.makePanel` sets
/// `layer.cornerRadius`/`masksToBounds` on this view directly), so the SwiftUI content
/// underneath doesn't need to know it's living inside a custom-shaped window.
private final class RoundedCornerHostingView<Content: View>: NSHostingView<Content> {
    override func layout() {
        super.layout()
        layer?.cornerRadius = LauncherWindowController.cornerRadius
    }
}
