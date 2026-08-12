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
/// SIZE (Tella-style): the live camera preview fills the entire window edge to edge
/// (`TellaLauncherView`); settings live in floating flat menus drawn ON TOP of the video
/// instead of growing the window underneath it (see `TellaLauncherView.FlatMenuOverlay`'s
/// doc comment). The window itself is no longer a single fixed size — it resizes (and
/// re-masks: circular for `.circle`, rounded-rect for `.square`/`.rectangle`) to
/// `LauncherSelfViewGeometry.resolve(shape:size:)` whenever the user picks a different
/// self-view "Вид"/"Размер" (`TellaLauncherView.selfViewControls`); `.rectangle`/`.medium`
/// is exactly the old fixed 340×470, so anyone who never touches those chips sees no change.
///
/// `Live`-ish/AppKit controller: excluded from the coverage gate via the `Views` path
/// segment (see `scripts/check-coverage.sh`'s `-ignore-filename-regex`) — this is a thin
/// AppKit window-lifecycle wrapper with no fake seam worth unit testing, same rationale
/// as `CameraPreviewWindowController`.
@MainActor
final class LauncherWindowController: NSObject, NSWindowDelegate {
    private static let frameDefaultsKey = "launcherWindowFrame"
    /// `Theme.Launcher.Radius.window` — kept as its own constant (rather than referencing
    /// `Theme` directly) since this file is a plain AppKit controller, not a SwiftUI view.
    /// Internal (not `private`) so `RoundedCornerHostingView` below, and `TellaLauncherView`
    /// (which clips its own root to match, since it draws full-bleed video edge to edge),
    /// can both read it.
    static let cornerRadius: CGFloat = 24

    private var panel: NSPanel?
    private var hostingView: RoundedCornerHostingView<LauncherView>?
    /// Auto-hides the panel the instant a recording actually starts (Loom-style: only the
    /// floating camera bubble/HUD stays on screen while recording — see this type's own
    /// doc comment). Subscribed once, in `makePanel()`.
    private var phaseCancellable: AnyCancellable?
    /// Resizes+re-masks the panel the instant the user picks a different self-view
    /// shape/size (`TellaLauncherView`'s chip row) — see `resizeForSelfViewGeometry()`.
    /// Subscribed once, in `makePanel()`.
    private var selfViewGeometryCancellable: AnyCancellable?
    private let viewModel: RecorderViewModel

    /// Resolves the panel's current target geometry from the view model's self-view
    /// shape/size — the single source of truth `LauncherView`'s SwiftUI `.frame` and this
    /// AppKit controller both derive from independently (see `LauncherView
    /// .selfViewGeometry`'s doc comment for why there are two call sites).
    private var currentGeometry: LauncherSelfViewGeometry {
        LauncherSelfViewGeometry.resolve(shape: viewModel.launcherShape, size: viewModel.launcherSize)
    }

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
        restoreOrDefaultPosition(panel)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let geometry = currentGeometry
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: geometry.contentSize),
                             styleMask: [.titled, .fullSizeContentView, .closable],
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
        panel.minSize = geometry.contentSize
        panel.maxSize = geometry.contentSize
        panel.delegate = self

        let container = RoundedCornerHostingView(rootView: LauncherView(viewModel: viewModel))
        container.wantsLayer = true
        container.cornerRadius = geometry.cornerRadius
        container.layer?.cornerRadius = geometry.cornerRadius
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

        // Direct user feedback on the old FIXED-size panel: "нельзя уменьшить" (can't
        // shrink). The self-view shape/size chips (`TellaLauncherView.selfViewControls`)
        // are the fix — this resizes+re-masks the actual `NSPanel` the instant either
        // changes, in lockstep with `LauncherView`'s own SwiftUI `.frame` (which reads the
        // same `LauncherSelfViewGeometry.resolve` independently).
        selfViewGeometryCancellable = Publishers.CombineLatest(viewModel.$launcherShape, viewModel.$launcherSize)
            .receive(on: DispatchQueue.main)
            .dropFirst() // the panel was already built above with the CURRENT geometry.
            .sink { [weak self] _, _ in self?.resizeForSelfViewGeometry() }

        return panel
    }

    /// Resizes the panel to the target geometry for the view model's current
    /// shape/size, re-clamped onto the current screen arrangement the same way a saved
    /// frame is at reopen (`LauncherWindowPlacement.resolve` — so growing the window, e.g.
    /// S→L, can never push it off-screen), and updates the rounded-corner/circular mask to
    /// match. Keeps the panel's top-left corner anchored (grows/shrinks down-and-right)
    /// rather than re-centering, so the window doesn't jump somewhere unexpected mid-pick.
    private func resizeForSelfViewGeometry() {
        guard let panel else { return }
        let geometry = currentGeometry

        panel.minSize = geometry.contentSize
        panel.maxSize = geometry.contentSize

        var proposed = panel.frame
        proposed.origin.y = panel.frame.maxY - geometry.contentSize.height
        proposed.size = geometry.contentSize

        let resolved = LauncherWindowPlacement.resolve(
            saved: proposed,
            screens: NSScreen.screens.map(\.visibleFrame),
            defaultFor: defaultRect(on: NSScreen.main))
        panel.setFrame(resolved, display: true, animate: true)

        hostingView?.cornerRadius = geometry.cornerRadius
        hostingView?.layer?.cornerRadius = geometry.cornerRadius
        persistFrame()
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
            defaultFor: defaultRect(on: NSScreen.main))
        panel.setFrame(resolved, display: false)
    }

    /// Default position sits near the status-item icon that opens this window: 16pt in from
    /// the right edge of the main screen's visible frame, 8pt below the menu bar, at
    /// whatever size the current shape/size selection resolves to (see `currentGeometry`).
    private func defaultRect(on screen: NSScreen?) -> NSRect {
        let size = currentGeometry.contentSize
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
    /// Mutable (not the old hardcoded `LauncherWindowController.cornerRadius` constant) —
    /// `.circle` needs a radius of half the (square) content width to render as a true
    /// circle, not the small fixed radius `.square`/`.rectangle` use. Defaults to the
    /// legacy fixed radius so a view constructed before its controller sets this explicitly
    /// still renders correctly.
    var cornerRadius: CGFloat = LauncherWindowController.cornerRadius

    override func layout() {
        super.layout()
        layer?.cornerRadius = cornerRadius
    }
}
