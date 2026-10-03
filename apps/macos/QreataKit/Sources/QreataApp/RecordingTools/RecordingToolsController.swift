import AppKit
import Carbon.HIToolbox
import MediaEffects
import SwiftUI

/// Recording-time tools: drawing and fixed blur areas made on top of the screen while a
/// recording runs. Owns one transparent overlay panel per screen plus a floating toolbar.
///
/// The panels belong to Qreata, so the capture filter's whole-application exclusion keeps
/// them out of the video (same as the camera bubble). The marks reach the recording through
/// `store` instead: the recorder burns them into every frame, and the overlay draws the same
/// `ScreenAnnotation`s with the same renderer, so what is on screen is what is recorded.
@MainActor
final class RecordingToolsController: ObservableObject {
    let store = RecordingToolsStore()
    @Published private(set) var activeTool: RecordingTool?
    @Published var color = RecordingToolColor.palette[0]
    /// Drawings and blur areas that stay until removed (laser strokes fade by themselves).
    @Published private(set) var itemCount = 0
    @Published private(set) var blurAreaCount = 0
    /// Elements blurred by clicking (owned by `ElementPrivacyController`).
    @Published var elementCount = 0 { didSet { updateToolbar() } }
    /// Short feedback under the toolbar, e.g. when a click found nothing to blur.
    @Published private(set) var notice: String?
    /// Stops the recording; wired by the camera bubble controller.
    var onStop: (() -> Void)?
    /// Reports the overlay window ids, so element tracking does not treat a full-screen
    /// transparent overlay as something covering every tracked element.
    var onWindowsChanged: ((Set<CGWindowID>) -> Void)?
    /// Element blur, provided by the owner (`ElementPrivacyController`). With the blur tool
    /// a click blurs the element under the pointer and a drag blurs a fixed area.
    var probeElement: ((CGPoint, @escaping (CGRect?) -> Void) -> Void)?
    var toggleElement: ((CGPoint) -> Void)?
    var clearElements: (() -> Void)?
    /// Outline of the element a click would blur (top-left desktop coordinates).
    fileprivate var hoverRect: CGRect?
    private var probing = false
    private var pendingProbe: CGPoint?
    private var pressPoint = CGPoint.zero

    private var overlays: [NSPanel] = []
    private var toolbar: NSPanel?
    private var laserTimer: Timer?
    private var screenObserver: NSObjectProtocol?
    private let hotKey = RecordingToolsHotKey()
    private var escapeHotKey: UInt32?
    private var noticeTask: Task<Void, Never>?
    private var lastTool = RecordingTool.pen

    var hasMarks: Bool { !store.isEmpty || elementCount > 0 }

    /// Called once a screen recording is live: arms the global shortcuts. They work from
    /// any app, so stopping never depends on finding the pill under the camera bubble.
    func beginSession() {
        hotKey.register(.init(keyCode: kVK_ANSI_D, modifiers: controlKey | optionKey) { [weak self] in
            guard let self else { return }
            if self.activeTool == nil { self.activate(self.lastTool) } else { self.deactivate() }
        })
        hotKey.register(.init(keyCode: kVK_ANSI_S, modifiers: controlKey | optionKey) { [weak self] in
            self?.onStop?()
        })
    }

    func activate(_ tool: RecordingTool) {
        activeTool = tool
        lastTool = tool
        showOverlays()
        overlays.forEach { $0.ignoresMouseEvents = false; $0.invalidateCursorRects(for: $0.contentView ?? NSView()) }
        // Key focus gives the overlay the tool shortcuts; Esc is a hot key on top of that,
        // so leaving drawing works even if the overlay never got focus.
        (overlays.first { $0.screen == NSScreen.main } ?? overlays.first)?.makeKey()
        if escapeHotKey == nil {
            escapeHotKey = hotKey.register(.init(keyCode: kVK_Escape, modifiers: 0) { [weak self] in self?.deactivate() })
        }
        updateToolbar()
    }

    /// Leaves drawing mode. Existing marks stay on screen (and in the recording); the
    /// overlay turns click-through so the apps underneath are usable again.
    func deactivate() {
        guard activeTool != nil else { return }
        store.finish()
        activeTool = nil
        hoverRect = nil
        if let escapeHotKey { hotKey.unregister(escapeHotKey) }
        escapeHotKey = nil
        overlays.forEach { $0.ignoresMouseEvents = true }
        refresh()
    }

    func toggle(_ tool: RecordingTool) {
        if activeTool == tool { deactivate() } else { activate(tool) }
    }

    func undo() { store.undo(); refresh() }
    func clear() { store.clear(); clearElements?(); elementCount = 0; refresh() }

    func endSession() {
        hotKey.unregisterAll()
        escapeHotKey = nil
        noticeTask?.cancel(); notice = nil
        hoverRect = nil
        activeTool = nil
        store.clear()
        laserTimer?.invalidate(); laserTimer = nil
        toolbar?.orderOut(nil); toolbar = nil
        closeOverlays()
        itemCount = 0; blurAreaCount = 0; elementCount = 0
    }

    func showNotice(_ text: String) {
        notice = text
        updateToolbar()
        noticeTask?.cancel()
        noticeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, !Task.isCancelled else { return }
            self.notice = nil
            self.updateToolbar()
        }
    }

    // MARK: Overlay callbacks

    fileprivate func strokeBegan(at point: CGPoint) {
        guard let activeTool else { return }
        pressPoint = point
        store.begin(activeTool, color: color, at: point)
        redraw(around: store.activeBounds)
    }

    fileprivate func strokeMoved(to point: CGPoint) {
        let before = store.activeBounds
        store.extend(to: point)
        redraw(around: before.map { $0.union(store.activeBounds ?? $0) })
    }

    fileprivate func strokeEnded() {
        if activeTool == .blurArea, let bounds = store.activeBounds,
           max(bounds.width, bounds.height) < RecordingToolsStore.minimumShapeSize {
            // A click, not a drag: remove the area under it, otherwise blur the element.
            store.cancelActive()
            if !store.removeBlurArea(at: pressPoint) { toggleElement?(pressPoint) }
        } else {
            store.finish()
        }
        hoverRect = nil
        refresh()
    }

    fileprivate func pointerMoved(to point: CGPoint) {
        guard activeTool == .blurArea, let probeElement else { return }
        guard !probing else { pendingProbe = point; return }
        probing = true
        probeElement(point) { [weak self] rect in
            guard let self else { return }
            self.probing = false
            if self.activeTool == .blurArea, rect != self.hoverRect {
                self.hoverRect = rect
                self.redraw(around: nil)
            }
            if let next = self.pendingProbe { self.pendingProbe = nil; self.pointerMoved(to: next) }
        }
    }

    // MARK: Windows

    private func refresh() {
        itemCount = store.permanentCount
        blurAreaCount = store.blurAreaCount
        if store.tickLasers() { startLaserTimer() }
        if activeTool == nil, store.isEmpty { closeOverlays() } else { redraw(around: nil) }
        updateToolbar()
    }

    private func redraw(around desktopRect: CGRect?) {
        for panel in overlays {
            guard let view = panel.contentView as? RecordingToolsOverlayView else { continue }
            if let desktopRect, !desktopRect.isNull {
                // Wide enough for the marker, arrow heads and the laser glow.
                view.setNeedsDisplay(view.local(desktopRect).insetBy(dx: -48, dy: -48))
            } else {
                view.needsDisplay = true
            }
        }
    }

    private func startLaserTimer() {
        guard laserTimer == nil else { return }
        laserTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !self.store.tickLasers() {
                    self.laserTimer?.invalidate(); self.laserTimer = nil
                    if self.activeTool == nil, self.store.isEmpty { self.closeOverlays(); return }
                }
                self.redraw(around: nil)
            }
        }
    }

    private func showOverlays() {
        guard overlays.isEmpty else { return }
        for screen in NSScreen.screens {
            let panel = OverlayPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
            panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
            // Above ordinary windows, below the camera bubble and recording pill (.floating).
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            panel.ignoresMouseEvents = activeTool == nil
            panel.acceptsMouseMovedEvents = true
            let view = RecordingToolsOverlayView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.controller = self
            panel.contentView = view
            panel.setFrame(screen.frame, display: false)
            overlays.append(panel)
            panel.orderFrontRegardless()
        }
        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.rebuildOverlays() }
            }
        }
        onWindowsChanged?(Set(overlays.map { CGWindowID($0.windowNumber) }))
    }

    private func rebuildOverlays() {
        guard !overlays.isEmpty else { return }
        overlays.forEach { $0.orderOut(nil) }; overlays = []
        showOverlays()
        if activeTool != nil { overlays.first?.makeKey() }
    }

    private func closeOverlays() {
        overlays.forEach { $0.orderOut(nil) }; overlays = []
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        onWindowsChanged?([])
    }

    /// The toolbar stays while drawing OR while anything drawn/blurred is left, so there is
    /// always a visible way to clear marks and to stop — never a mark with no way out.
    private func updateToolbar() {
        guard activeTool != nil || hasMarks || notice != nil else {
            toolbar?.orderOut(nil)
            return
        }
        let panel: NSPanel
        if let toolbar {
            panel = toolbar
        } else {
            panel = ToolbarPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
            panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
            // Above the bubble and its pill: this is the surface the author works with now.
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.contentView = FirstMouseHostingView(rootView: RecordingToolbarView(controller: self))
            toolbar = panel
        }
        guard let hosting = panel.contentView else { return }
        let size = hosting.fittingSize
        let top = panel.isVisible ? panel.frame.maxY : (NSScreen.main?.visibleFrame.maxY ?? 800) - 12
        let midX = panel.isVisible ? panel.frame.midX : (NSScreen.main?.visibleFrame.midX ?? 600)
        panel.setFrame(CGRect(x: midX - size.width / 2, y: top - size.height, width: size.width, height: size.height),
                       display: true)
        hosting.frame = CGRect(origin: .zero, size: size)
        panel.orderFrontRegardless()
    }
}

/// Clicks on the toolbar must act on the first press even though Qreata is not the
/// active application and the drawing overlay may hold key focus.
private final class ToolbarPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override var acceptsFirstResponder: Bool { false }
}

private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { !ignoresMouseEvents }
    override var canBecomeMain: Bool { false }
}

/// Full-screen transparent canvas. Flipped, so its coordinates match the top-left space
/// `AnnotationRenderer.draw` and the store's desktop coordinates use.
private final class RecordingToolsOverlayView: NSView {
    weak var controller: RecordingToolsController?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func viewDidMoveToWindow() { window?.makeFirstResponder(self) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    /// This screen's frame in top-left desktop coordinates.
    private var desktopFrame: CGRect {
        guard let frame = window?.frame else { return .zero }
        return CGRect(x: frame.minX, y: CGDisplayBounds(CGMainDisplayID()).height - frame.maxY,
                      width: frame.width, height: frame.height)
    }
    func local(_ desktopRect: CGRect) -> CGRect {
        let frame = desktopFrame
        return desktopRect.offsetBy(dx: -frame.minX, dy: -frame.minY)
    }
    private func desktopPoint(for event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        let frame = desktopFrame
        return CGPoint(x: frame.minX + point.x, y: frame.minY + point.y)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        controller?.strokeBegan(at: desktopPoint(for: event))
    }
    override func mouseDragged(with event: NSEvent) { controller?.strokeMoved(to: desktopPoint(for: event)) }
    override func mouseUp(with event: NSEvent) { controller?.strokeEnded() }
    override func mouseMoved(with event: NSEvent) { controller?.pointerMoved(to: desktopPoint(for: event)) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseMoved, .inVisibleRect], owner: self))
    }
    override func keyDown(with event: NSEvent) {
        guard let controller else { return }
        if event.keyCode == 53 || event.keyCode == 36 || event.keyCode == 76 {
            controller.deactivate()
        } else if event.keyCode == 6, event.modifierFlags.contains(.command) {
            controller.undo()
        } else if !event.modifierFlags.contains(.command),
                  let tool = RecordingTool.allCases.first(where: { $0.keyCode == event.keyCode }) {
            controller.activate(tool)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, let store = controller?.store else { return }
        for rect in store.blurAreas { drawBlurArea(local(rect), pending: false, in: context) }
        if let pending = store.pendingBlurArea { drawBlurArea(local(pending), pending: true, in: context) }
        AnnotationRenderer.draw(store.annotations(in: desktopFrame), in: context, size: bounds.size)
        if let hover = controller?.hoverRect, store.pendingBlurArea == nil {
            let path = CGPath(roundedRect: local(hover).insetBy(dx: -2, dy: -2), cornerWidth: 5, cornerHeight: 5, transform: nil)
            context.addPath(path)
            context.setFillColor(CGColor(srgbRed: 0.957, green: 0.247, blue: 0.369, alpha: 0.12))
            context.fillPath()
            context.addPath(path)
            context.setStrokeColor(CGColor(srgbRed: 0.957, green: 0.247, blue: 0.369, alpha: 1))
            context.setLineWidth(2)
            context.strokePath()
        }
    }

    /// The real blur exists only in the recording; on screen the area is marked with a
    /// light veil so the author can still read what is underneath.
    private func drawBlurArea(_ rect: CGRect, pending: Bool, in context: CGContext) {
        let path = CGPath(roundedRect: rect.insetBy(dx: 1, dy: 1), cornerWidth: 4, cornerHeight: 4, transform: nil)
        context.saveGState()
        context.addPath(path)
        context.setFillColor(CGColor(gray: 0.5, alpha: pending ? 0.18 : 0.32))
        context.fillPath()
        context.addPath(path)
        context.setStrokeColor(CGColor(srgbRed: 0.957, green: 0.247, blue: 0.369, alpha: 0.95))
        context.setLineWidth(2)
        context.setLineDash(phase: 0, lengths: [6, 4])
        context.strokePath()
        context.restoreGState()
    }
}
