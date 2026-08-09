import Foundation
import ScreenCaptureKit
import AppKit

/// Snapshot of the main display's geometry, resolved once at recording start.
public struct DisplayInfo: Equatable, Sendable {
    public let displayID: CGDirectDisplayID
    public let width: Int
    public let height: Int
    public let scaleFactor: Double

    public init(displayID: CGDirectDisplayID, width: Int, height: Int, scaleFactor: Double) {
        self.displayID = displayID
        self.width = width
        self.height = height
        self.scaleFactor = scaleFactor
    }

    /// Resolves the primary shareable display via `SCShareableContent`.
    ///
    /// `SCDisplay.width/height` are reported in points, not pixels; the scale factor is
    /// taken from `NSScreen.main.backingScaleFactor` (the simplest correct source in an
    /// environment where the SCK display and the main `NSScreen` are the same physical
    /// display, which holds for the single-display capture this recorder targets).
    public static func mainDisplay() async throws -> DisplayInfo {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.current
        } catch {
            throw mapShareableContentError(error)
        }
        guard let display = content.displays.first else {
            throw RecordingError.deviceUnavailable("no display")
        }
        let scaleFactor = NSScreen.main?.backingScaleFactor ?? 2.0
        return DisplayInfo(displayID: display.displayID,
                            width: display.width,
                            height: display.height,
                            scaleFactor: scaleFactor)
    }
}

/// Mirrors `ScreenTrackRecorderLive`'s `mapStartError` precision: only a declined/TCC-denied
/// SCK error maps to `.permissionDenied`; every other `SCShareableContent` failure (e.g. no
/// displays connected, SCK internal error) maps to `.deviceUnavailable` with the underlying
/// description instead of being lumped into permission-denied.
private func mapShareableContentError(_ error: Error) -> RecordingError {
    let nsError = error as NSError
    if nsError.domain == SCStreamError.errorDomain,
       let code = SCStreamError.Code(rawValue: nsError.code),
       code == .userDeclined {
        return .permissionDenied("screen")
    }
    return .deviceUnavailable(nsError.localizedDescription)
}
