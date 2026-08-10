import Foundation
import ScreenCaptureKit
import AppKit

/// Snapshot of the main display's geometry, resolved once at recording start.
public struct DisplayInfo: Equatable, Sendable {
    public let displayID: CGDirectDisplayID
    public let width: Int
    public let height: Int
    public let scaleFactor: Double
    /// Human-readable label for a display picker, e.g. "Дисплей 1 (1728×1117)".
    public var name: String

    public init(displayID: CGDirectDisplayID, width: Int, height: Int, scaleFactor: Double,
                name: String = "") {
        self.displayID = displayID
        self.width = width
        self.height = height
        self.scaleFactor = scaleFactor
        self.name = name.isEmpty ? "Дисплей (\(width)×\(height))" : name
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
            throw RecordingError.deviceUnavailable("экран: нет доступных дисплеев")
        }
        let scaleFactor = NSScreen.main?.backingScaleFactor ?? 2.0
        return DisplayInfo(displayID: display.displayID,
                            width: display.width,
                            height: display.height,
                            scaleFactor: scaleFactor,
                            name: displayName(for: display.displayID, index: 1,
                                              width: display.width, height: display.height))
    }

    /// Resolves every shareable display via `SCShareableContent`, in the order SCK reports
    /// them, for a display picker in the record-setup UI.
    public static func allDisplays() async throws -> [DisplayInfo] {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.current
        } catch {
            throw mapShareableContentError(error)
        }
        guard !content.displays.isEmpty else {
            throw RecordingError.deviceUnavailable("экран: нет доступных дисплеев")
        }
        return content.displays.enumerated().map { index, display in
            let scaleFactor = matchingScreen(for: display.displayID)?.backingScaleFactor ?? 2.0
            return DisplayInfo(displayID: display.displayID,
                                width: display.width,
                                height: display.height,
                                scaleFactor: scaleFactor,
                                name: displayName(for: display.displayID, index: index + 1,
                                                   width: display.width, height: display.height))
        }
    }

    /// The `NSScreen` whose backing `CGDirectDisplayID` matches, if any — used both for the
    /// screen's localized name and its backing scale factor.
    private static func matchingScreen(for displayID: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == displayID
        }
    }

    /// Prefers the matching `NSScreen`'s localized name (e.g. "Built-in Retina Display");
    /// falls back to a numbered label with pixel dimensions when no match is found, e.g.
    /// "Дисплей 2 (1728×1117)".
    private static func displayName(for displayID: CGDirectDisplayID, index: Int,
                                     width: Int, height: Int) -> String {
        if let screen = matchingScreen(for: displayID) {
            return screen.localizedName
        }
        return "Дисплей \(index) (\(width)×\(height))"
    }
}

/// Shared by `DisplayInfo`'s `mapShareableContentError` and `ScreenTrackRecorderLive`'s
/// `mapStartError` (kept in sync — see that type's doc comment): only a declined/TCC-denied
/// `SCShareableContent`/SCK failure maps to `.permissionDenied`; every other failure (no
/// displays connected, SCK internal error) maps to `.deviceUnavailable` with the underlying
/// description instead of being lumped into permission-denied.
///
/// `SCStreamError.Code.userDeclined` is the documented signal, but in the field a denied/
/// not-yet-granted screen-recording TCC state hasn't reliably come back that way — it can
/// surface as a different `SCStreamError` code, or a generic `SCShareableContent` failure
/// whose `localizedDescription` mentions the TCC denial. Treating both forms as a
/// permission error (instead of only the exact `.userDeclined` code) avoids misclassifying
/// a real permission problem as "device unavailable".
func isScreenPermissionError(_ error: Error) -> Bool {
    let nsError = error as NSError
    if nsError.domain == SCStreamError.errorDomain,
       let code = SCStreamError.Code(rawValue: nsError.code),
       code == .userDeclined {
        return true
    }
    let description = nsError.localizedDescription.lowercased()
    return description.contains("tcc") || description.contains("declined")
}

private func mapShareableContentError(_ error: Error) -> RecordingError {
    guard isScreenPermissionError(error) else {
        return .deviceUnavailable("экран: \((error as NSError).localizedDescription)")
    }
    return .permissionDenied("screen")
}
