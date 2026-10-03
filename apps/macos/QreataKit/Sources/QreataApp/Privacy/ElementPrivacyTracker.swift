import AppKit
import ApplicationServices
import EditModel
import Recorder

/// Retains actual accessibility objects. Never substitutes a coordinate or a similarly
/// labelled element on a different page. No text/value contents are stored or logged.
final class ElementPrivacyTracker: ScreenElementPrivacyProviding, @unchecked Sendable {
    struct Anchor {
        let id: String
        let element: AXUIElement
        let window: AXUIElement
        let document: AXUIElement?
        let documentURL: String?
        let pid: pid_t
        let windowID: CGWindowID
        let role: String
        let windowContext: String?
        let selectedRect: CGRect
    }
    struct Window {
        let id: CGWindowID
        let pid: pid_t
        let rect: CGRect
        let layer: Int
    }
    private let lock = NSLock()
    private var anchors: [Anchor] = []
    private var ignoredWindows: Set<CGWindowID> = []
    private let trackingQueue = DispatchQueue(label: "qreata.privacy.tracking", qos: .userInitiated)
    private var revision = 0
    private struct CachedResolution {
        let frame: CGRect
        let target: CaptureTarget?
        var regions: [PrivacyRegion]?
        var updatedAt: Double = 0
        var pending = false
    }
    private var resolutions: [CachedResolution] = []
    func setIgnoredWindows(_ ids: Set<CGWindowID>) {
        lock.lock(); ignoredWindows = ids; lock.unlock()
    }
    private func windowsForTracking() -> [Window] {
        lock.lock(); let ignored = ignoredWindows; lock.unlock()
        // The system compositor also publishes transparent desktop/Dock layers.
        // Select application windows; retain our floating controls as blockers.
        return Self.windows().filter { !ignored.contains($0.id) && ($0.layer == 0 || $0.pid == ownPID) }
    }
    private func changedSelection() {
        revision += 1; resolutions.removeAll()
    }
    private let ownPID = ProcessInfo.processInfo.processIdentifier
    var selection: [Anchor] {
        get { lock.lock(); defer { lock.unlock() }; return anchors }
        set { lock.lock(); anchors = newValue; changedSelection(); lock.unlock() }
    }
    func toggle(_ anchor: Anchor) {
        lock.lock(); defer { lock.unlock() }
        if let index = anchors.firstIndex(where: { CFEqual($0.element, anchor.element) }) { anchors.remove(at: index) }
        else if anchors.count < 8 { anchors.append(anchor) }
        changedSelection()
    }
    static func windows() -> [Window] {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return info.compactMap { item in
            guard let id = item[kCGWindowNumber as String] as? UInt32,
                  let pid = item[kCGWindowOwnerPID as String] as? Int32,
                  let bounds = item[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  (item[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { return nil }
            let layer = item[kCGWindowLayer as String] as? Int ?? 0
            return Window(id: id, pid: pid, rect: rect, layer: layer)
        }
    }
    static func selectableWindow(at point: CGPoint, windows: [Window], ownPID: pid_t) -> Window? {
        guard let front = windows.first(where: { $0.rect.contains(point) }),
              front.pid != ownPID, front.layer == 0 else { return nil }
        return front
    }
    func candidate(at point: CGPoint, diagnostics: Bool = false) -> Anchor? {
        let windows = windowsForTracking()
        if diagnostics {
            let front = windows.first { $0.rect.contains(point) }
            FileLog.log("Privacy: click x=\(Int(point.x)) y=\(Int(point.y)) frontPID=\(front?.pid ?? 0) layer=\(front?.layer ?? -1) ownPID=\(ownPID)")
        }
        guard AXIsProcessTrusted(), let window = Self.selectableWindow(at: point, windows: windows, ownPID: ownPID),
        NSRunningApplication(processIdentifier: window.pid)?.bundleIdentifier != Bundle.main.bundleIdentifier else { return nil }
        let app = AXUIElementCreateApplication(window.pid)
        AXUIElementSetMessagingTimeout(app, 0.04)
        exposeWebContent(app, pid: window.pid)
        if diagnostics {
            let frames = (Self.children(app, attribute: kAXWindowsAttribute) ?? []).compactMap(Self.rect)
            FileLog.log("Privacy: target window bounds=\(window.rect), AX bounds=\(frames)")
        }
        // Query the actual app tree: global AX hit testing can return our transparent
        // picker window even when passed an application element.
        guard let axWindows = Self.children(app, attribute: kAXWindowsAttribute),
              let actualWindow = axWindows.first(where: {
                  guard let rect = Self.rect($0) else { return false }
                  return abs(rect.minX - window.rect.minX) < 4 && abs(rect.minY - window.rect.minY) < 4
                      && abs(rect.width - window.rect.width) < 4
              }),
              var element = Self.nativeHit(app, at: point, pid: window.pid, window: actualWindow)
                ?? Self.hit(in: actualWindow, at: point) else { return nil }
        var actualPID: pid_t = 0
        guard AXUIElementGetPid(element, &actualPID) == .success,
              actualPID == window.pid, actualPID != ownPID else { return nil }
        // Some apps expose text runs without geometry; select their immediate semantic parent.
        for _ in 0..<4 {
            if Self.rect(element) != nil { break }
            guard let parent = Self.element(element, kAXParentAttribute) else { return nil }; element = parent
        }
        let role = Self.string(element, kAXRoleAttribute) ?? ""
        if diagnostics { FileLog.log("Privacy: candidate role=\(role), bounds=\(String(describing: Self.rect(element))), PID=\(actualPID)") }
        guard !["AXApplication", "AXWindow", "AXWebArea", "AXScrollArea", "AXUnknown"].contains(role),
              let rect = Self.rect(element), rect.width >= 2, rect.height >= 2,
              rect.width * rect.height < window.rect.width * window.rect.height * 0.9,
              let axWindow = Self.element(element, kAXWindowAttribute) ?? Self.ancestor(element, role: "AXWindow") else { return nil }
        let document = Self.ancestor(element, role: "AXWebArea")
        return Anchor(id: UUID().uuidString, element: element, window: axWindow, document: document,
                      documentURL: document.flatMap { Self.string($0, kAXURLAttribute) },
                      pid: window.pid, windowID: window.id, role: role,
                      windowContext: Self.string(axWindow, kAXDocumentAttribute) ?? Self.string(axWindow, kAXTitleAttribute), selectedRect: rect)
    }

    // Called by the media queue. Never sends synchronous IPC to another application.
    func regions(in captureFrame: CGRect, target: CaptureTarget?) -> [PrivacyRegion]? {
        let now = CACurrentMediaTime()
        lock.lock()
        if anchors.isEmpty { lock.unlock(); return [] }
        var index = resolutions.firstIndex { $0.frame == captureFrame && $0.target == target }
        if index == nil {
            if resolutions.count >= 4 { resolutions.removeFirst() }
            resolutions.append(CachedResolution(frame: captureFrame, target: target, regions: nil))
            index = resolutions.count - 1
        }
        let slot = index!
        let cached = resolutions[slot]
        let shouldRefresh = !cached.pending && now - cached.updatedAt >= 0.06
        if shouldRefresh { resolutions[slot].pending = true }
        let version = revision
        lock.unlock()
        if shouldRefresh {
            trackingQueue.async { [weak self] in
                guard let self else { return }
                let result = self.resolveRegions(in: captureFrame, target: target)
                self.lock.lock(); defer { self.lock.unlock() }
                guard self.revision == version,
                      let slot = self.resolutions.firstIndex(where: { $0.frame == captureFrame && $0.target == target }) else { return }
                self.resolutions[slot].regions = result
                self.resolutions[slot].updatedAt = CACurrentMediaTime()
                self.resolutions[slot].pending = false
            }
        }
        return now - cached.updatedAt <= 0.3 ? cached.regions : nil
    }

    private func resolveRegions(in captureFrame: CGRect, target: CaptureTarget?) -> [PrivacyRegion]? {
        Thread.current.threadDictionary.removeObject(forKey: "QreataPrivacyAXFailure")
        let selected = selection
        guard !selected.isEmpty else { return [] }
        guard AXIsProcessTrusted() else { return nil }
        let windows = windowsForTracking()
        var capture = captureFrame
        var isolatedWindow: UInt32?
        if case .window(let target) = target {
            isolatedWindow = target.windowID
            guard let info = windows.first(where: { $0.id == target.windowID }) else { return nil }
            capture = info.rect
        }
        var result: [PrivacyRegion] = []
        let deadline = CACurrentMediaTime() + 0.2
        for anchor in selected {
            if CACurrentMediaTime() > deadline { return nil }
            if let isolatedWindow, isolatedWindow != anchor.windowID { continue }
            if case .application(let application) = target,
               NSRunningApplication(processIdentifier: anchor.pid)?.bundleIdentifier != application.bundleIdentifier { continue }
            guard let windowIndex = windows.firstIndex(where: { $0.id == anchor.windowID && $0.pid == anchor.pid }) else { continue }
            AXUIElementSetMessagingTimeout(anchor.element, 0.04)
            guard let rect = Self.rect(anchor.element),
                  let currentWindow = Self.element(anchor.element, kAXWindowAttribute) ?? Self.ancestor(anchor.element, role: "AXWindow"),
                  CFEqual(currentWindow, anchor.window) else { continue }
            var clip = windows[windowIndex].rect.intersection(capture)
            var ancestor: AXUIElement? = anchor.element
            var hidden = false
            for _ in 0..<24 {
                guard let node = ancestor else { break }
                if Self.bool(node, "AXHidden") == true { hidden = true; break }
                let role = Self.string(node, kAXRoleAttribute)
                if role == "AXScrollArea" || role == "AXWebArea", let bounds = Self.rect(node) { clip = clip.intersection(bounds) }
                if role == "AXWindow" { break }
                ancestor = Self.element(node, kAXParentAttribute)
            }
            guard !hidden, !clip.isNull, !clip.isEmpty else { continue }
            // Browser tab/page identity plus hit testing prevents a stale AX frame from
            // blurring unrelated content occupying the same coordinates.
            if anchor.document == nil,
               (Self.string(anchor.window, kAXDocumentAttribute) ?? Self.string(anchor.window, kAXTitleAttribute)) != anchor.windowContext { continue }
            if let document = anchor.document {
                guard let currentDocument = Self.ancestor(anchor.element, role: "AXWebArea"), CFEqual(document, currentDocument),
                      Self.string(currentDocument, kAXURLAttribute) == anchor.documentURL else { continue }
            }
            let frontWindows = Array(windows.prefix(windowIndex))
            // Qreata's own windows are excluded from capture, so the recorded pixels under
            // the camera bubble or the pill still show the element: never let them punch a
            // hole in its blur.
            let occluders = isolatedWindow == nil ? frontWindows.filter { window in
                if window.pid == ownPID { return false }
                if case .application = target { return window.pid == anchor.pid }
                return true
            }.map(\.rect) : []
            let pieces = ElementPrivacyGeometry.visibleRects(rect, clip: clip, covering: occluders)
            guard let visible = pieces.first else { continue }
            // App-scoped hit testing may resolve a different window of the same app.
            // Hold the protected frame for isolated-window capture in that ambiguous case.
            if isolatedWindow != nil, frontWindows.contains(where: {
                $0.pid == anchor.pid && $0.rect.intersects(visible)
            }) { return nil }
            guard let hit = Self.hit(in: anchor.window, at: CGPoint(x: visible.midX, y: visible.midY)),
                  Self.isDescendant(hit, of: anchor.element) else { continue }
            for (index, piece) in pieces.enumerated() {
                if let region = ElementPrivacyGeometry.region(piece, capture: capture, id: "\(anchor.id)-\(index)") { result.append(region) }
            }
        }
        if Thread.current.threadDictionary["QreataPrivacyAXFailure"] as? Bool == true { return nil }
        return result
    }
    /// Chrome and Electron apps (Claude, Slack, VS Code…) expose only an empty group for web
    /// content until an assistive client asks for the full tree. These are the attributes
    /// VoiceOver sets; asked once per process.
    private var exposedPIDs: Set<pid_t> = []
    private func exposeWebContent(_ app: AXUIElement, pid: pid_t) {
        lock.lock()
        let inserted = exposedPIDs.insert(pid).inserted
        lock.unlock()
        guard inserted else { return }
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
           Self.chromiumBrowsers.contains(bundle) {
            AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
    }
    private static let chromiumBrowsers: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.canary", "com.google.Chrome.beta", "com.microsoft.edgemac",
        "com.brave.Browser", "ru.yandex.desktop.yandex-browser", "company.thebrowser.Browser",
        "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "org.chromium.Chromium"
    ]

    /// The application's own hit test: fast and exact in browsers, where walking a deep web
    /// tree runs out of budget. Accepted only when it lands in the target process and window.
    static func nativeHit(_ app: AXUIElement, at point: CGPoint, pid: pid_t, window: AXUIElement) -> AXUIElement? {
        var result: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &result) == .success,
              let element = result else { return nil }
        var elementPID: pid_t = 0
        guard AXUIElementGetPid(element, &elementPID) == .success, elementPID == pid,
              let elementWindow = Self.element(element, kAXWindowAttribute) ?? ancestor(element, role: "AXWindow"),
              CFEqual(elementWindow, window) else { return nil }
        return element
    }

    static func children(_ node: AXUIElement, attribute: String = kAXChildrenAttribute) -> [AXUIElement]? {
        value(node, attribute) as? [AXUIElement]
    }

    /// Geometry-guided descent through the selected window's current tree. This also
    /// validates the active browser tab without letting our overlay intercept the lookup.
    static func hit(in window: AXUIElement, at point: CGPoint) -> AXUIElement? {
        var budget = 600
        let deadline = CACurrentMediaTime() + 0.15
        func visit(_ node: AXUIElement, depth: Int) -> AXUIElement? {
            guard budget > 0, depth < 32, CACurrentMediaTime() < deadline else { return nil }
            budget -= 1
            let bounds = rect(node)
            if let bounds, !bounds.contains(point) { return nil }
            for child in (children(node) ?? []).reversed() {
                if let hit = visit(child, depth: depth + 1) { return hit }
            }
            return bounds?.contains(point) == true ? node : nil
        }
        return visit(window, depth: 0)
    }

    static func value(_ node: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(node, attribute as CFString, &value)
        if status == .cannotComplete || status == .apiDisabled {
            Thread.current.threadDictionary["QreataPrivacyAXFailure"] = true
        }
        guard status == .success else { return nil }
        return value
    }
    static func element(_ node: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value = value(node, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
    static func string(_ node: AXUIElement, _ attribute: String) -> String? {
        guard let value = value(node, attribute) else { return nil }
        if let url = value as? URL { return url.absoluteString }
        return value as? String
    }
    static func bool(_ node: AXUIElement, _ attribute: String) -> Bool? { value(node, attribute) as? Bool }
    static func rect(_ node: AXUIElement) -> CGRect? {
        guard let position = value(node, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = value(node, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero; var dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point), AXValueGetValue(size as! AXValue, .cgSize, &dimensions),
              dimensions.width > 0, dimensions.height > 0 else { return nil }
        return CGRect(origin: point, size: dimensions)
    }
    static func ancestor(_ node: AXUIElement, role: String) -> AXUIElement? {
        var current: AXUIElement? = node
        for _ in 0..<32 {
            guard let element = current else { return nil }
            if string(element, kAXRoleAttribute) == role { return element }
            current = self.element(element, kAXParentAttribute)
        }
        return nil
    }
    static func isDescendant(_ node: AXUIElement, of parent: AXUIElement) -> Bool {
        var current: AXUIElement? = node
        for _ in 0..<32 {
            guard let element = current else { return false }
            if CFEqual(element, parent) { return true }
            current = self.element(element, kAXParentAttribute)
        }
        return false
    }
}
