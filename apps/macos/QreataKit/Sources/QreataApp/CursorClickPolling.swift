import Foundation

/// Detects left-button edges from AppKit's permissionless pressed-button bitmask.
///
/// `NSEvent.addGlobalMonitor…` is more precise when Accessibility is granted, but a
/// recorder must not silently lose click effects just because that optional permission is
/// absent. Sampling this state alongside the existing 60 Hz pointer polling gives the
/// cursor timeline a reliable fallback with at most one timer tick of timing error.
/// The timer and the optional AppKit monitor can be represented as `@Sendable`
/// closures by newer Swift toolchains. The mutable edge state is therefore protected
/// explicitly, rather than relying on the current main-run-loop delivery detail.
/// Every access to `leftButtonDown` is made while `lock` is held.
final class CursorClickPolling: @unchecked Sendable {
    private let lock = NSLock()
    private var leftButtonDown: Bool

    init(pressedMouseButtons: Int) {
        leftButtonDown = Self.leftButtonIsDown(in: pressedMouseButtons)
    }

    /// `true` means a new mouse-down edge, `false` means a mouse-up edge, and `nil`
    /// means the button state did not change since the last sample.
    func transition(pressedMouseButtons: Int) -> Bool? {
        lock.lock()
        defer { lock.unlock() }
        let next = Self.leftButtonIsDown(in: pressedMouseButtons)
        guard next != leftButtonDown else { return nil }
        leftButtonDown = next
        return next
    }

    /// Mouse-button polling is the fallback unless a global AppKit monitor was actually
    /// installed. Accessibility trust alone is not enough: monitor installation can fail.
    static func usesPollingFallback(globalMonitorInstalled: Bool) -> Bool {
        !globalMonitorInstalled
    }

    private static func leftButtonIsDown(in pressedMouseButtons: Int) -> Bool {
        pressedMouseButtons & 1 != 0
    }
}
