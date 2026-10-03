import AppKit
import ApplicationServices
import Recorder
import SwiftUI

@MainActor
final class ElementPrivacyController {
    let tracker = ElementPrivacyTracker()
    private var panels: [NSPanel] = []
    private var hiddenWindows: [NSWindow] = []
    /// Other Qreata overlays that cover the screen without hiding anything (the drawing
    /// canvas): they must neither block element picking nor count as covering an element.
    var externalIgnoredWindows: Set<CGWindowID> = [] { didSet { updateIgnoredWindows() } }
    private func updateIgnoredWindows() {
        tracker.setIgnoredWindows(Set((panels + previewPanels + [banner].compactMap { $0 }).map { CGWindowID($0.windowNumber) })
            .union(externalIgnoredWindows))
    }
    private var banner: NSPanel?
    private var original: [ElementPrivacyTracker.Anchor] = []
    private var completion: (() -> Void)?
    private var countChanged: ((Int) -> Void)?
    private let queue = DispatchQueue(label: "qreata.privacy.element-picker", qos: .userInitiated)
    private var busy = false
    private var pendingPicks = 0
    private var deferredFinish: Bool?
    private var generation = 0
    private var previewTimer: Timer?
    private var previewPanels: [NSPanel] = []
    private var previewBusy = false
    private var candidate: ElementPrivacyTracker.Anchor?
    private var pendingPoint: CGPoint?

    // MARK: One-click flow (the recording tools' blur)
    //
    // No pause, no modal picker: the blur tool asks what is under the pointer and toggles
    // it. Lookups run on the same serial queue as the picker's.

    /// The element a click at `point` would blur, for the hover outline.
    func probe(at point: CGPoint, completion: @escaping (CGRect?) -> Void) {
        guard AXIsProcessTrusted() else { completion(nil); return }
        let tracker = tracker
        queue.async {
            let rect = tracker.candidate(at: point)?.selectedRect
            Task { @MainActor in completion(rect) }
        }
    }

    /// Blurs the element at `point`, or removes its blur when it is already selected.
    /// `completion` gets the new selection count, or nil when nothing selectable was there.
    func toggle(at point: CGPoint, completion: @escaping (Int?) -> Void) {
        let tracker = tracker
        queue.async { [weak self] in
            var candidate = tracker.candidate(at: point, diagnostics: true)
            if candidate == nil {
                // Chromium/Electron build their web accessibility tree only after being asked
                // (`candidate` asks); give it a moment and look again before giving up.
                Thread.sleep(forTimeInterval: 0.5)
                candidate = tracker.candidate(at: point, diagnostics: true)
            }
            Task { @MainActor [weak self] in
                guard let self, let candidate else { NSSound.beep(); completion(nil); return }
                tracker.toggle(candidate)
                FileLog.log("Privacy: one-click elements=\(tracker.selection.count), role=\(candidate.role), targetPID=\(candidate.pid)")
                if tracker.selection.isEmpty { self.stopPreview() } else { self.startPreview() }
                completion(tracker.selection.count)
            }
        }
    }

    func clearSelection() {
        tracker.selection = []
        stopPreview()
    }

    var hasAccess: Bool { AXIsProcessTrusted() }

    func presentAccessAlert() {
        let alert = NSAlert()
        alert.messageText = QreataL10n.tr("privacy.access.title")
        alert.informativeText = QreataL10n.tr("privacy.access.body")
        alert.addButton(withTitle: QreataL10n.tr("privacy.access.settings"))
        alert.addButton(withTitle: QreataL10n.tr("privacy.cancel"))
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { PermissionsServiceLive().openSettings(for: .accessibility) }
    }

    func begin(onCountChanged: @escaping (Int) -> Void, onDone: @escaping () -> Void) {
        guard panels.isEmpty else { return }
        guard AXIsProcessTrusted() else {
            presentAccessAlert()
            onDone(); return
        }
        stopPreview()
        original = tracker.selection; completion = onDone; countChanged = onCountChanged
        hiddenWindows = NSApp.windows.filter { $0.isVisible && $0.level == .normal }
        hiddenWindows.forEach { $0.orderOut(nil) }
        generation += 1
        for screen in NSScreen.screens {
            let panel = PickerPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
            panel.level = .screenSaver; panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let view = ElementPickerView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.onHover = { [weak self] point in self?.hover(point) }
            view.onPick = { [weak self] point in self?.pick(point) }
            view.onDone = { [weak self] in self?.finish(cancel: false) }
            view.onCancel = { [weak self] in self?.finish(cancel: true) }
            panel.contentView = view; panel.acceptsMouseMovedEvents = true
            panels.append(panel); panel.orderFrontRegardless()
        }
        panels.first?.makeKey()
        updateBanner()
        updateIgnoredWindows()
    }
    func cancelForSessionEnd() {
        if !panels.isEmpty { completion = nil; finish(cancel: true) }
        stopPreview()
    }

    func finish(cancel: Bool) {
        if !cancel && pendingPicks > 0 { deferredFinish = cancel; return }
        deferredFinish = nil
        generation += 1
        if cancel { tracker.selection = original }
        countChanged?(tracker.selection.count)
        panels.forEach { $0.orderOut(nil) }; panels = []
        banner?.orderOut(nil); banner = nil
        hiddenWindows.forEach { $0.orderFront(nil) }; hiddenWindows = []
        updateIgnoredWindows()
        candidate = nil; pendingPoint = nil
        let callback = completion; completion = nil; countChanged = nil
        if !tracker.selection.isEmpty { startPreview() } else { stopPreview() }
        callback?()
    }
    private func startPreview() {
        guard previewTimer == nil else { return }
        previewTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshPreview() }
        }
        refreshPreview()
    }
    private func stopPreview() {
        previewTimer?.invalidate(); previewTimer = nil
        previewPanels.forEach { $0.orderOut(nil) }; previewPanels = []
        updateIgnoredWindows()
    }
    private func refreshPreview() {
        guard !previewBusy, !tracker.selection.isEmpty else { return }
        let height = CGDisplayBounds(CGMainDisplayID()).height
        let desktop = NSScreen.screens.map { screen in
            CGRect(x: screen.frame.minX, y: height - screen.frame.maxY, width: screen.frame.width, height: screen.frame.height)
        }.reduce(CGRect.null) { $0.union($1) }
        guard !desktop.isNull else { return }
        previewBusy = true
        let tracker = tracker
        queue.async { [weak self] in
            let regions = tracker.regions(in: desktop, target: nil)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.previewBusy = false
                guard self.previewTimer != nil else { return }
                let rects = (regions ?? []).prefix(24).map { region in
                    CGRect(x: desktop.minX + region.x * desktop.width,
                           y: height - desktop.minY - (region.y + region.height) * desktop.height,
                           width: region.width * desktop.width, height: region.height * desktop.height)
                }
                while self.previewPanels.count > rects.count { self.previewPanels.removeLast().orderOut(nil) }
                for (index, rect) in rects.enumerated() {
                    if index == self.previewPanels.count {
                        let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
                        panel.level = .floating; panel.ignoresMouseEvents = true
                        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
                        let effect = NSVisualEffectView()
                        effect.material = .popover; effect.blendingMode = .behindWindow; effect.state = .active
                        panel.contentView = effect
                        self.previewPanels.append(panel)
                        panel.orderFrontRegardless()
                    }
                    let panel = self.previewPanels[index]
                    if panel.frame != rect { panel.setFrame(rect, display: true) }
                }
                self.updateIgnoredWindows()
            }
        }
    }

    private func hover(_ point: CGPoint) {
        pendingPoint = point
        guard !busy else { return }
        busy = true
        let generation = generation
        let tracker = tracker
        queue.async { [weak self] in
            let candidate = tracker.candidate(at: point)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.busy = false
                guard self.generation == generation, !self.panels.isEmpty else { return }
                self.candidate = candidate
                for panel in self.panels {
                    guard let view = panel.contentView as? ElementPickerView else { continue }
                    view.highlight = candidate?.selectedRect
                    view.selectedRects = tracker.selection.map(\.selectedRect)
                }
                if let pending = self.pendingPoint, pending != point { self.hover(pending) }
            }
        }
    }
    private func pick(_ point: CGPoint) {
        pendingPicks += 1
        let generation = generation
        let tracker = tracker
        queue.async { [weak self] in
            let candidate = tracker.candidate(at: point, diagnostics: true)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.pendingPicks = max(0, self.pendingPicks - 1)
                guard self.generation == generation, !self.panels.isEmpty else { return }
                if let candidate {
                    tracker.toggle(candidate); self.countChanged?(tracker.selection.count)
                    if tracker.selection.isEmpty { self.stopPreview() } else { self.startPreview() }
                    FileLog.log("Privacy: selected elements=\(tracker.selection.count), role=\(candidate.role), targetPID=\(candidate.pid)")
                }
                NSSound.beepIfUnavailable(candidate == nil)
                self.updateBanner(unavailable: candidate == nil)
                self.hover(point)
                if let finish = self.deferredFinish, self.pendingPicks == 0 { self.finish(cancel: finish) }
            }
        }
    }
    private func updateBanner(unavailable: Bool = false) {
        let panel = banner ?? PickerPanel(contentRect: CGRect(x: 0, y: 0, width: 690, height: 92),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = .clear
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(QreataL10n.tr("privacy.title")).font(.headline)
                Text("· \(tracker.selection.count)").foregroundStyle(Theme.accent)
                Spacer()
                Button(QreataL10n.tr("privacy.clearElements")) {
                    self.tracker.selection = []; self.countChanged?(0); self.updateBanner()
                    if let point = self.pendingPoint { self.hover(point) }
                }.buttonStyle(.plain)
                Button(QreataL10n.tr("privacy.cancel")) { self.finish(cancel: true) }.buttonStyle(.bordered)
                Button(QreataL10n.tr("privacy.doneElements")) { self.finish(cancel: false) }
                    .buttonStyle(.borderedProminent).tint(Theme.accent)
            }
            Text(QreataL10n.tr(unavailable ? "privacy.elementUnavailable" : "privacy.elementPickHint"))
                .font(.callout).foregroundStyle(.secondary)
        }.padding(16).frame(width: 690, height: 92).background(Theme.Light.surface)
            .foregroundStyle(Theme.Light.textPrimary).clipShape(RoundedRectangle(cornerRadius: 14)))
        if let screen = NSScreen.main {
            panel.setFrameOrigin(CGPoint(x: screen.visibleFrame.midX - 345, y: screen.visibleFrame.maxY - 110))
        }
        banner = panel; panel.orderFrontRegardless()
        updateIgnoredWindows()
    }
}

private final class PickerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class ElementPickerView: NSView {
    var onHover: ((CGPoint) -> Void)?
    var onPick: ((CGPoint) -> Void)?
    var onDone: (() -> Void)?
    var onCancel: (() -> Void)?
    var highlight: CGRect? { didSet { needsDisplay = true } }
    var selectedRects: [CGRect] = [] { didSet { needsDisplay = true } }
    override var acceptsFirstResponder: Bool { true }
    override func viewDidMoveToWindow() { window?.makeFirstResponder(self) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseMoved, .inVisibleRect], owner: self))
    }
    private func desktopPoint(for event: NSEvent) -> CGPoint {
        let point = window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
        return CGPoint(x: point.x, y: CGDisplayBounds(CGMainDisplayID()).height - point.y)
    }
    override func mouseMoved(with event: NSEvent) { NSCursor.crosshair.set(); onHover?(desktopPoint(for: event)) }
    override func mouseDown(with event: NSEvent) { onPick?(desktopPoint(for: event)) }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onCancel?() }
        else if event.keyCode == 36 || event.keyCode == 76 { onDone?() }
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        for rect in selectedRects { paint(rect, selected: true) }
        if let highlight { paint(highlight, selected: false) }
    }
    private func paint(_ rect: CGRect, selected: Bool) {
        guard let window else { return }
        let desktopRect = CGRect(x: rect.minX, y: CGDisplayBounds(CGMainDisplayID()).height - rect.maxY,
                                 width: rect.width, height: rect.height)
        let local = convert(window.convertFromScreen(desktopRect), from: nil)
        let path = NSBezierPath(roundedRect: local, xRadius: 4, yRadius: 4)
        NSColor.systemPink.withAlphaComponent(selected ? 0.25 : 0.08).setFill(); path.fill()
        NSColor.systemPink.setStroke(); path.lineWidth = selected ? 3 : 2; path.stroke()
    }
}

private extension NSSound {
    static func beepIfUnavailable(_ unavailable: Bool) { if unavailable { beep() } }
}
