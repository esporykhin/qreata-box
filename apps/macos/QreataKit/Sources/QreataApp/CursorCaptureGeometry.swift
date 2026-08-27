import AppKit
import CoreGraphics
import Foundation

/// Converts AppKit's global, bottom-left-origin mouse coordinates into the normalized,
/// top-left-origin coordinate space stored in `cursor.json`.
///
/// The geometry deliberately belongs to the display being recorded rather than
/// `NSScreen.main`: a recording can target any display, and normalizing against the main
/// display made events on a secondary capture either land at a clamped edge or disappear.
struct CursorCaptureGeometry: Equatable {
    let frame: CGRect

    init(frame: CGRect) {
        self.frame = frame
    }

    init?(displayID: CGDirectDisplayID) {
        guard let screen = NSScreen.screens.first(where: { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == displayID
        }) else {
            return nil
        }
        self.init(frame: screen.frame)
    }

    /// Returns `nil` for a point outside the captured display. Recording a pointer event
    /// from another monitor as a clamped x/y edge is worse than omitting it: it produces
    /// a misleading edge click, which in turn generates an incorrect auto-zoom.
    func normalizedPoint(_ point: CGPoint) -> (x: Double, y: Double)? {
        guard frame.width > 0, frame.height > 0, frame.contains(point) else { return nil }
        let x = (point.x - frame.minX) / frame.width
        let y = 1 - (point.y - frame.minY) / frame.height
        return (min(1, max(0, Double(x))), min(1, max(0, Double(y))))
    }
}
