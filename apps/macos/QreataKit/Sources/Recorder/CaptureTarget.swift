import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

/// A persisted, user-selected source for a screen recording.
///
/// This type intentionally stores only stable identities.  A label or a window title is
/// useful to show in the picker, but is never used to "guess" a replacement when the
/// source disappears.  Replacing a missing source with the main display is an especially
/// dangerous failure mode: it can silently record confidential material from the wrong
/// screen.
public enum CaptureTarget: Codable, Equatable, Sendable {
    case display(CaptureDisplayTarget)
    case window(CaptureWindowTarget)
    case application(CaptureApplicationTarget)
    case area(CaptureAreaTarget)

    private enum CodingKeys: String, CodingKey {
        case kind
        case display
        case window
        case application
        case area
    }

    private enum Kind: String, Codable {
        case display
        case window
        case application
        case area
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .display:
            self = .display(try container.decode(CaptureDisplayTarget.self, forKey: .display))
        case .window:
            self = .window(try container.decode(CaptureWindowTarget.self, forKey: .window))
        case .application:
            self = .application(try container.decode(CaptureApplicationTarget.self, forKey: .application))
        case .area:
            self = .area(try container.decode(CaptureAreaTarget.self, forKey: .area))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .display(target):
            try container.encode(Kind.display, forKey: .kind)
            try container.encode(target, forKey: .display)
        case let .window(target):
            try container.encode(Kind.window, forKey: .kind)
            try container.encode(target, forKey: .window)
        case let .application(target):
            try container.encode(Kind.application, forKey: .kind)
            try container.encode(target, forKey: .application)
        case let .area(target):
            try container.encode(Kind.area, forKey: .kind)
            try container.encode(target, forKey: .area)
        }
    }
}

/// Stable identity of a physical display.  `displayID` is a Core Graphics display ID,
/// stored as an unsigned integer to keep the persisted format independent of AppKit.
public struct CaptureDisplayTarget: Codable, Equatable, Sendable {
    public var displayID: UInt32
    /// Informational only; never used for matching.
    public var displayName: String?

    public init(displayID: UInt32, displayName: String? = nil) {
        self.displayID = displayID
        self.displayName = displayName
    }
}

/// Stable identity of a window at the time the source was selected.
///
/// Window IDs can be recycled by macOS, therefore the owning application's bundle ID is
/// part of the identity and must match too.  Titles are display-only metadata.
public struct CaptureWindowTarget: Codable, Equatable, Sendable {
    public var windowID: UInt32
    public var owningApplicationBundleIdentifier: String
    public var title: String?

    public init(windowID: UInt32,
                owningApplicationBundleIdentifier: String,
                title: String? = nil) {
        self.windowID = windowID
        self.owningApplicationBundleIdentifier = owningApplicationBundleIdentifier
        self.title = title
    }
}

/// Stable identity of an application capture source.
public struct CaptureApplicationTarget: Codable, Equatable, Sendable {
    public var bundleIdentifier: String
    /// Informational only; never used for matching.
    public var applicationName: String?

    public init(bundleIdentifier: String, applicationName: String? = nil) {
        self.bundleIdentifier = bundleIdentifier
        self.applicationName = applicationName
    }
}

/// A normalized crop on one physical display.  Coordinates start at the display's
/// top-left; all values are fractions of the display's visible capture bounds.
public struct CaptureAreaTarget: Codable, Equatable, Sendable {
    public var displayID: UInt32
    public var normalizedRect: NormalizedRect

    public init(displayID: UInt32, normalizedRect: NormalizedRect) {
        self.displayID = displayID
        self.normalizedRect = normalizedRect
    }
}

/// Explicit area choices used by the lightweight launcher picker. The persisted payload is
/// still the normalized rect, so a future drag overlay can replace these presets without a
/// migration or altered recorder semantics.
public enum CaptureAreaPreset: String, CaseIterable, Equatable, Sendable {
    case center80, leftHalf, rightHalf, topHalf, bottomHalf

    public var normalizedRect: NormalizedRect {
        // All literals are invariant-checked once here; a programmer error is preferable
        // to silently saving a malformed capture target.
        switch self {
        case .center80: return try! NormalizedRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        case .leftHalf: return try! NormalizedRect(x: 0, y: 0, width: 0.5, height: 1)
        case .rightHalf: return try! NormalizedRect(x: 0.5, y: 0, width: 0.5, height: 1)
        case .topHalf: return try! NormalizedRect(x: 0, y: 0, width: 1, height: 0.5)
        case .bottomHalf: return try! NormalizedRect(x: 0, y: 0.5, width: 1, height: 0.5)
        }
    }
}

/// A non-empty rect wholly contained by the unit square.
public struct NormalizedRect: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) throws {
        guard Self.isValid(x: x, y: y, width: width, height: height) else {
            throw CaptureTargetError.invalidNormalizedRect(x: x, y: y, width: width, height: height)
        }
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    private enum CodingKeys: String, CodingKey {
        case x
        case y
        case width
        case height
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(x: container.decode(Double.self, forKey: .x),
                      y: container.decode(Double.self, forKey: .y),
                      width: container.decode(Double.self, forKey: .width),
                      height: container.decode(Double.self, forKey: .height))
    }

    private static func isValid(x: Double, y: Double, width: Double, height: Double) -> Bool {
        x.isFinite && y.isFinite && width.isFinite && height.isFinite &&
        x >= 0 && y >= 0 && width > 0 && height > 0 &&
        x <= 1 && y <= 1 && width <= 1 && height <= 1 &&
        x + width <= 1 && y + height <= 1
    }
}

/// Explicit privacy exclusions applied to display/area filters and enforced for selected
/// window/application sources.  The recorder's own bundle is added separately by the
/// integration layer, because it is runtime-specific and must never be opt-in.
public struct CapturePrivacyPolicy: Codable, Equatable, Sendable {
    public var excludedApplicationBundleIdentifiers: Set<String>
    public var excludedWindowIDs: Set<UInt32>

    public init(excludedApplicationBundleIdentifiers: Set<String> = [],
                excludedWindowIDs: Set<UInt32> = []) {
        self.excludedApplicationBundleIdentifiers = Set(
            excludedApplicationBundleIdentifiers.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        self.excludedWindowIDs = excludedWindowIDs
    }

    public func effectiveExcludedApplicationBundleIdentifiers(
        ownApplicationBundleIdentifier: String?
    ) -> Set<String> {
        guard let ownApplicationBundleIdentifier,
              !ownApplicationBundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return excludedApplicationBundleIdentifiers
        }
        return excludedApplicationBundleIdentifiers.union([ownApplicationBundleIdentifier])
    }

    public func excludes(applicationBundleIdentifier: String) -> Bool {
        excludedApplicationBundleIdentifiers.contains(applicationBundleIdentifier)
    }

    public func excludes(window: CaptureWindowSource) -> Bool {
        excludedWindowIDs.contains(window.windowID) ||
        excludes(applicationBundleIdentifier: window.owningApplicationBundleIdentifier)
    }
}

/// A shareable display snapshot.  It is deliberately a value type so target selection is
/// deterministic and unit-testable without a live ScreenCaptureKit permission grant.
public struct CaptureDisplaySource: Equatable, Sendable {
    public var displayID: UInt32
    public var widthInPoints: Int
    public var heightInPoints: Int
    /// `nil` means no trustworthy backing-pixel conversion could be resolved for this
    /// display.  An area target then fails explicitly instead of inventing a scale.
    public var backingScaleFactor: Double?
    public var displayName: String
    /// Global AppKit/SCK desktop coordinates, when ScreenCaptureKit reported them. This
    /// is not persisted; it is the live canvas used for cursor normalization.
    public var desktopFrame: CaptureDesktopRect?

    public init(displayID: UInt32, widthInPoints: Int, heightInPoints: Int,
                backingScaleFactor: Double?, displayName: String,
                desktopFrame: CaptureDesktopRect? = nil) {
        self.displayID = displayID
        self.widthInPoints = widthInPoints
        self.heightInPoints = heightInPoints
        self.backingScaleFactor = backingScaleFactor
        self.displayName = displayName
        self.desktopFrame = desktopFrame
    }

    /// `SCDisplay` sizes are points; crop/output geometry uses backing pixels.
    public var pixelSize: CapturePixelSize? {
        guard widthInPoints > 0, heightInPoints > 0,
              let backingScaleFactor,
              backingScaleFactor.isFinite, backingScaleFactor > 0 else { return nil }
        return CapturePixelSize(width: Int((Double(widthInPoints) * backingScaleFactor).rounded()),
                                height: Int((Double(heightInPoints) * backingScaleFactor).rounded()))
    }
}

public struct CaptureWindowSource: Equatable, Sendable {
    public var windowID: UInt32
    public var owningApplicationBundleIdentifier: String
    public var title: String?
    /// Live desktop bounds, used for click/cursor normalization for an independent window.
    public var desktopFrame: CaptureDesktopRect?

    public init(windowID: UInt32, owningApplicationBundleIdentifier: String, title: String? = nil,
                desktopFrame: CaptureDesktopRect? = nil) {
        self.windowID = windowID
        self.owningApplicationBundleIdentifier = owningApplicationBundleIdentifier
        self.title = title
        self.desktopFrame = desktopFrame
    }
}

public struct CaptureApplicationSource: Equatable, Sendable {
    public var bundleIdentifier: String
    public var applicationName: String
    /// The display that provides this application's current capture canvas. It is a live
    /// catalogue fact, not part of the user's persisted identity.
    public var captureDisplayID: UInt32?
    /// Every live display containing one of the app's windows. A multi-display app is
    /// rejected for now instead of recording only one of its windows without telling the
    /// user; correct support requires coordinated multi-stream capture.
    public var visibleDisplayIDs: Set<UInt32>

    public init(bundleIdentifier: String, applicationName: String,
                captureDisplayID: UInt32? = nil, visibleDisplayIDs: Set<UInt32> = []) {
        self.bundleIdentifier = bundleIdentifier
        self.applicationName = applicationName
        self.captureDisplayID = captureDisplayID
        self.visibleDisplayIDs = visibleDisplayIDs
    }
}

/// Value snapshot of the ScreenCaptureKit shareable content catalogue.
public struct CaptureSourceCatalog: Equatable, Sendable {
    public var displays: [CaptureDisplaySource]
    public var windows: [CaptureWindowSource]
    public var applications: [CaptureApplicationSource]

    public init(displays: [CaptureDisplaySource], windows: [CaptureWindowSource],
                applications: [CaptureApplicationSource]) {
        self.displays = displays
        self.windows = windows
        self.applications = applications
    }

    /// Reads SCK once and immediately converts its reference objects into a testable value
    /// snapshot.  Windows with no owning bundle ID cannot be persisted safely and are not
    /// offered as stable window targets.
    public static func loadFromSystem(
        displayName: @Sendable (UInt32, Int, Int, Int) -> String = { _, width, height, index in
            "Display \(index + 1) (\(width)×\(height))"
        }
    ) async throws -> CaptureSourceCatalog {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.current
        } catch {
            throw CaptureTargetError.catalogUnavailable(error.localizedDescription)
        }

        let displays = content.displays.enumerated().map { index, display in
            CaptureDisplaySource(displayID: display.displayID,
                                 widthInPoints: display.width,
                                 heightInPoints: display.height,
                                 backingScaleFactor: backingScaleFactor(for: display.displayID),
                                 displayName: displayName(display.displayID, display.width, display.height, index),
                                 desktopFrame: CaptureDesktopRect(display.frame))
        }
        let windows = content.windows.compactMap { window -> CaptureWindowSource? in
            guard let bundleIdentifier = window.owningApplication?.bundleIdentifier,
                  !bundleIdentifier.isEmpty else { return nil }
            return CaptureWindowSource(windowID: window.windowID,
                                       owningApplicationBundleIdentifier: bundleIdentifier,
                                       title: window.title,
                                       desktopFrame: CaptureDesktopRect(window.frame))
        }
        let applications = content.applications.compactMap { application -> CaptureApplicationSource? in
            let bundleIdentifier = application.bundleIdentifier
            guard !bundleIdentifier.isEmpty else { return nil }
            let appWindows = content.windows.filter {
                $0.owningApplication?.bundleIdentifier == bundleIdentifier
            }
            // SCK's including-applications filter needs a display canvas. Pick only a
            // display that geometrically contains one of this app's current windows; do
            // not silently substitute the main display when there is no such canvas.
            let displayIDs = Set(displays.compactMap { display -> UInt32? in
                guard let frame = display.desktopFrame,
                      appWindows.contains(where: { CaptureDesktopRect($0.frame).intersects(frame) }) else { return nil }
                return display.displayID
            })
            return CaptureApplicationSource(bundleIdentifier: bundleIdentifier,
                                            applicationName: application.applicationName,
                                            captureDisplayID: displayIDs.count == 1 ? displayIDs.first : nil,
                                            visibleDisplayIDs: displayIDs)
        }
        return CaptureSourceCatalog(displays: displays, windows: windows, applications: applications)
    }

    /// SCK gives display dimensions in points.  Resolve the associated AppKit screen for
    /// its backing scale rather than assuming that the main display's scale applies to a
    /// secondary monitor.  If the display has disappeared from AppKit in the meantime,
    /// Core Graphics' current display mode gives the same conversion.  If neither source
    /// knows the scale, retain `nil` rather than falsely reporting a 1× display.
    private static func backingScaleFactor(for displayID: UInt32) -> Double? {
        if let screenScale = NSScreen.screens.first(where: {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32) == displayID
        })?.backingScaleFactor {
            return Double(screenScale)
        }
        guard let mode = CGDisplayCopyDisplayMode(displayID), mode.width > 0 else { return nil }
        let scale = Double(mode.pixelWidth) / Double(mode.width)
        return scale.isFinite && scale > 0 ? scale : nil
    }
}

/// A global desktop-space rectangle. Keeping this tiny value type out of the persisted
/// target means source identity remains stable while cursor geometry can be refreshed every
/// time SCK is started or restarted.
public struct CaptureDesktopRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }

    public init(_ rect: CGRect) {
        self.init(x: rect.origin.x, y: rect.origin.y, width: rect.width, height: rect.height)
    }

    public var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    public func intersects(_ other: CaptureDesktopRect) -> Bool {
        cgRect.intersects(other.cgRect)
    }
}

public struct CapturePixelSize: Equatable, Sendable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

/// Pixel-space crop rectangle, using a top-left coordinate origin.
public struct CapturePixelRect: Equatable, Sendable {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// A ScreenCaptureKit `SCStreamConfiguration.sourceRect` in logical display points.
/// It intentionally keeps fractional values: backing pixels need not align to whole
/// logical points on all displays, and SCK accepts a `CGRect` in point coordinates.
public struct CaptureSourceRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public enum CaptureSourceResolution: Equatable, Sendable {
    case display(CaptureDisplaySource)
    case window(CaptureWindowSource)
    case application(application: CaptureApplicationSource, display: CaptureDisplaySource)
    /// Pass `sourceRectInPoints` to SCK's `SCStreamConfiguration.sourceRect`; use the
    /// output pixel rect's size for the encoded output dimensions.  Do not use its x/y as
    /// a source rect — those are backing pixels, not SCK coordinates.
    case area(display: CaptureDisplaySource,
              sourceRectInPoints: CaptureSourceRect,
              outputPixelRect: CapturePixelRect)
}

/// Pure matching policy for persisted targets.  It has no fallback branch by design:
/// callers must make the unavailable source visible and ask the user to pick a new one.
public enum CaptureTargetResolver {
    public static func legacyDefault(in catalog: CaptureSourceCatalog, mainDisplayID: UInt32?) throws -> CaptureTarget {
        guard let mainDisplayID,
              catalog.displays.contains(where: { $0.displayID == mainDisplayID }) else {
            throw CaptureTargetError.targetNotFound(.display)
        }
        return .display(CaptureDisplayTarget(displayID: mainDisplayID))
    }

    public static func resolve(_ target: CaptureTarget,
                               in catalog: CaptureSourceCatalog,
                               privacy: CapturePrivacyPolicy = .init(),
                               ownApplicationBundleIdentifier: String? = nil) throws -> CaptureSourceResolution {
        switch target {
        case let .display(target):
            guard let display = catalog.displays.first(where: { $0.displayID == target.displayID }) else {
                throw CaptureTargetError.targetNotFound(.display)
            }
            return .display(display)

        case let .window(target):
            guard !target.owningApplicationBundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw CaptureTargetError.invalidWindowIdentity
            }
            guard let window = catalog.windows.first(where: {
                $0.windowID == target.windowID &&
                $0.owningApplicationBundleIdentifier == target.owningApplicationBundleIdentifier
            }) else {
                throw CaptureTargetError.targetNotFound(.window)
            }
            try ensureCapturable(window: window, privacy: privacy,
                                ownApplicationBundleIdentifier: ownApplicationBundleIdentifier)
            return .window(window)

        case let .application(target):
            guard !target.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw CaptureTargetError.invalidApplicationIdentity
            }
            guard let application = catalog.applications.first(where: {
                $0.bundleIdentifier == target.bundleIdentifier
            }) else {
                throw CaptureTargetError.targetNotFound(.application)
            }
            try ensureCapturable(applicationBundleIdentifier: application.bundleIdentifier,
                                privacy: privacy,
                                ownApplicationBundleIdentifier: ownApplicationBundleIdentifier)
            if application.visibleDisplayIDs.count > 1 {
                throw CaptureTargetError.applicationSpansMultipleDisplays
            }
            guard let displayID = application.captureDisplayID,
                  let display = catalog.displays.first(where: { $0.displayID == displayID }) else {
                throw CaptureTargetError.applicationHasNoCaptureCanvas
            }
            return .application(application: application, display: display)

        case let .area(target):
            guard let display = catalog.displays.first(where: { $0.displayID == target.displayID }) else {
                throw CaptureTargetError.targetNotFound(.area)
            }
            guard let pixelSize = display.pixelSize, pixelSize.width > 0, pixelSize.height > 0 else {
                throw CaptureTargetError.invalidDisplayGeometry(displayID: target.displayID)
            }
            return .area(display: display,
                         sourceRectInPoints: sourceRect(for: target.normalizedRect, in: display),
                         outputPixelRect: outputPixelRect(for: target.normalizedRect, in: pixelSize))
        }
    }

    /// Exact logical-point geometry for `SCStreamConfiguration.sourceRect`.
    public static func sourceRect(for normalizedRect: NormalizedRect,
                                  in display: CaptureDisplaySource) -> CaptureSourceRect {
        CaptureSourceRect(x: normalizedRect.x * Double(display.widthInPoints),
                          y: normalizedRect.y * Double(display.heightInPoints),
                          width: normalizedRect.width * Double(display.widthInPoints),
                          height: normalizedRect.height * Double(display.heightInPoints))
    }

    /// Backing-pixel geometry for the rendered/encoded crop.  Floor the origin and ceil
    /// the far edge so no requested edge pixel is lost, while always clamping to bounds.
    public static func outputPixelRect(for normalizedRect: NormalizedRect,
                                       in pixelSize: CapturePixelSize) -> CapturePixelRect {
        let maxX = pixelSize.width
        let maxY = pixelSize.height
        let left = min(max(Int((normalizedRect.x * Double(maxX)).rounded(.down)), 0), maxX)
        let top = min(max(Int((normalizedRect.y * Double(maxY)).rounded(.down)), 0), maxY)
        let right = min(max(Int(((normalizedRect.x + normalizedRect.width) * Double(maxX)).rounded(.up)), left), maxX)
        let bottom = min(max(Int(((normalizedRect.y + normalizedRect.height) * Double(maxY)).rounded(.up)), top), maxY)
        return CapturePixelRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    private static func ensureCapturable(window: CaptureWindowSource,
                                         privacy: CapturePrivacyPolicy,
                                         ownApplicationBundleIdentifier: String?) throws {
        try ensureCapturable(applicationBundleIdentifier: window.owningApplicationBundleIdentifier,
                            privacy: privacy,
                            ownApplicationBundleIdentifier: ownApplicationBundleIdentifier)
        guard !privacy.excludes(window: window) else {
            throw CaptureTargetError.targetExcludedByPrivacy(.window)
        }
    }

    private static func ensureCapturable(applicationBundleIdentifier: String,
                                         privacy: CapturePrivacyPolicy,
                                         ownApplicationBundleIdentifier: String?) throws {
        if applicationBundleIdentifier == ownApplicationBundleIdentifier {
            throw CaptureTargetError.ownApplicationCannotBeCaptured
        }
        if privacy.excludes(applicationBundleIdentifier: applicationBundleIdentifier) {
            throw CaptureTargetError.targetExcludedByPrivacy(.application)
        }
    }
}

public enum CaptureTargetKind: String, Equatable, Sendable {
    case display
    case window
    case application
    case area
}

public enum CaptureTargetError: Error, Equatable, Sendable {
    case invalidNormalizedRect(x: Double, y: Double, width: Double, height: Double)
    case invalidWindowIdentity
    case invalidApplicationIdentity
    case invalidDisplayGeometry(displayID: UInt32)
    case targetNotFound(CaptureTargetKind)
    case targetExcludedByPrivacy(CaptureTargetKind)
    case ownApplicationCannotBeCaptured
    case catalogUnavailable(String)
    case applicationHasNoCaptureCanvas
    case applicationSpansMultipleDisplays
}

extension CaptureTargetError {
    /// Non-user-facing, stable diagnostic text for logs and tests. Presentation belongs to
    /// the app's localized boundary (`CaptureTargetErrorMessage`).
    public var diagnosticDescription: String {
        switch self {
        case .targetNotFound(let kind):
            return "selected capture target is unavailable: \(kind.rawValue)"
        case .targetExcludedByPrivacy:
            return "selected capture target is excluded by privacy policy"
        case .ownApplicationCannotBeCaptured:
            return "own application cannot be captured"
        case .applicationHasNoCaptureCanvas:
            return "selected application has no capture canvas"
        case .applicationSpansMultipleDisplays:
            return "selected application spans multiple displays"
        case .invalidDisplayGeometry:
            return "selected display has invalid geometry"
        case .invalidNormalizedRect:
            return "selected area has invalid normalized rect"
        case .invalidWindowIdentity, .invalidApplicationIdentity:
            return "selected capture target has invalid identity"
        case .catalogUnavailable(let message):
            return "capture source catalogue unavailable: \(message)"
        }
    }
}

/// Fresh, concrete SCK objects for one stream start. This is deliberately rebuilt before
/// the initial writer and on every SCK restart: a target that vanishes must fail the take
/// visibly, never turn into a recording of a different display.
public struct LiveCaptureSource: @unchecked Sendable {
    public let filter: SCContentFilter
    public let sourceRectInPoints: CGRect?
    public let widthInPoints: Int
    public let heightInPoints: Int
    public let backingScaleFactor: Double
    public let cursorFrame: CaptureDesktopRect

    public init(filter: SCContentFilter, sourceRectInPoints: CGRect?, widthInPoints: Int,
                heightInPoints: Int, backingScaleFactor: Double, cursorFrame: CaptureDesktopRect) {
        self.filter = filter
        self.sourceRectInPoints = sourceRectInPoints
        self.widthInPoints = widthInPoints
        self.heightInPoints = heightInPoints
        self.backingScaleFactor = backingScaleFactor
        self.cursorFrame = cursorFrame
    }
}

/// The sole ScreenCaptureKit filter resolver used by `ScreenTrackRecorderLive` for both
/// initial start and automatic restart. `target == nil` is the legacy mode only: it may
/// choose the main display. Any explicit target goes through `CaptureTargetResolver` and
/// therefore has no fallback behaviour.
public final class ScreenCaptureSourceFactory: @unchecked Sendable {
    private let target: CaptureTarget?
    private let privacy: CapturePrivacyPolicy
    private let ownApplicationBundleIdentifier: String?

    public init(target: CaptureTarget?, privacy: CapturePrivacyPolicy = .init(),
                ownApplicationBundleIdentifier: String? = Bundle.main.bundleIdentifier) {
        self.target = target
        self.privacy = privacy
        self.ownApplicationBundleIdentifier = ownApplicationBundleIdentifier
    }

    public func resolve() async throws -> LiveCaptureSource {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.current
        } catch {
            throw CaptureTargetError.catalogUnavailable(error.localizedDescription)
        }
        let catalog = try await CaptureSourceCatalog.loadFromSystem()
        let target = try legacyOrExplicitTarget(in: catalog)
        let resolution = try CaptureTargetResolver.resolve(target, in: catalog, privacy: privacy,
                                                           ownApplicationBundleIdentifier: ownApplicationBundleIdentifier)
        let excludedApps = privacy.effectiveExcludedApplicationBundleIdentifiers(
            ownApplicationBundleIdentifier: ownApplicationBundleIdentifier)
        let excludedApplications = content.applications.filter {
            excludedApps.contains($0.bundleIdentifier)
        }
        let excludedWindows = content.windows.filter {
            privacy.excludedWindowIDs.contains($0.windowID)
        }

        switch resolution {
        case .display(let display):
            let scDisplay = try scDisplay(display.displayID, in: content)
            return try makeDisplaySource(filter: SCContentFilter(display: scDisplay,
                                                                  excludingApplications: excludedApplications,
                                                                  exceptingWindows: excludedWindows),
                                         display: display, sourceRect: nil)

        case .area(let display, let sourceRect, _):
            let scDisplay = try scDisplay(display.displayID, in: content)
            let rect = CGRect(x: sourceRect.x, y: sourceRect.y,
                              width: sourceRect.width, height: sourceRect.height)
            let cursorFrame = try areaCursorFrame(display: display, sourceRect: sourceRect)
            return LiveCaptureSource(filter: SCContentFilter(display: scDisplay,
                                                              excludingApplications: excludedApplications,
                                                              exceptingWindows: excludedWindows),
                                     sourceRectInPoints: rect,
                                     widthInPoints: max(1, Int(rect.width.rounded(.up))),
                                     heightInPoints: max(1, Int(rect.height.rounded(.up))),
                                     backingScaleFactor: try scale(for: display), cursorFrame: cursorFrame)

        case .window(let window):
            guard let scWindow = content.windows.first(where: {
                $0.windowID == window.windowID &&
                $0.owningApplication?.bundleIdentifier == window.owningApplicationBundleIdentifier
            }) else { throw CaptureTargetError.targetNotFound(.window) }
            guard let frame = window.desktopFrame, frame.width > 0, frame.height > 0 else {
                throw CaptureTargetError.targetNotFound(.window)
            }
            let display = try displayFor(frame: frame, in: catalog)
            return LiveCaptureSource(filter: SCContentFilter(desktopIndependentWindow: scWindow),
                                     sourceRectInPoints: nil,
                                     widthInPoints: max(1, Int(frame.width.rounded(.up))),
                                     heightInPoints: max(1, Int(frame.height.rounded(.up))),
                                     backingScaleFactor: try scale(for: display), cursorFrame: frame)

        case .application(let application, let display):
            let scDisplay = try scDisplay(display.displayID, in: content)
            guard let scApplication = content.applications.first(where: {
                $0.bundleIdentifier == application.bundleIdentifier
            }) else { throw CaptureTargetError.targetNotFound(.application) }
            // Only excluded windows belonging to the selected application can affect an
            // including-applications filter. The target app itself was checked above, so
            // Qreata/private apps cannot be accidentally included here.
            let appExcludedWindows = excludedWindows.filter {
                $0.owningApplication?.bundleIdentifier == application.bundleIdentifier
            }
            return try makeDisplaySource(filter: SCContentFilter(display: scDisplay,
                                                                  including: [scApplication],
                                                                  exceptingWindows: appExcludedWindows),
                                         display: display, sourceRect: nil)
        }
    }

    private func legacyOrExplicitTarget(in catalog: CaptureSourceCatalog) throws -> CaptureTarget {
        if let target { return target }
        // This is the only allowed main-display fallback: older settings did not contain a
        // target at all. As soon as a user selects anything, that identity is strict.
        let mainID = NSScreen.main?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32
        return try CaptureTargetResolver.legacyDefault(in: catalog, mainDisplayID: mainID)
    }

    private func scDisplay(_ id: UInt32, in content: SCShareableContent) throws -> SCDisplay {
        guard let display = content.displays.first(where: { $0.displayID == id }) else {
            throw CaptureTargetError.targetNotFound(.display)
        }
        return display
    }

    private func makeDisplaySource(filter: SCContentFilter, display: CaptureDisplaySource,
                                   sourceRect: CGRect?) throws -> LiveCaptureSource {
        guard let frame = display.desktopFrame else { throw CaptureTargetError.invalidDisplayGeometry(displayID: display.displayID) }
        return LiveCaptureSource(filter: filter, sourceRectInPoints: sourceRect,
                                 widthInPoints: display.widthInPoints, heightInPoints: display.heightInPoints,
                                 backingScaleFactor: try scale(for: display), cursorFrame: frame)
    }

    private func scale(for display: CaptureDisplaySource) throws -> Double {
        guard let scale = display.backingScaleFactor, scale.isFinite, scale > 0 else {
            throw CaptureTargetError.invalidDisplayGeometry(displayID: display.displayID)
        }
        return scale
    }

    private func displayFor(frame: CaptureDesktopRect, in catalog: CaptureSourceCatalog) throws -> CaptureDisplaySource {
        guard let display = catalog.displays.first(where: { $0.desktopFrame?.intersects(frame) == true }) else {
            throw CaptureTargetError.targetNotFound(.window)
        }
        return display
    }

    private func areaCursorFrame(display: CaptureDisplaySource, sourceRect: CaptureSourceRect) throws -> CaptureDesktopRect {
        guard let frame = display.desktopFrame else { throw CaptureTargetError.invalidDisplayGeometry(displayID: display.displayID) }
        // SCK sourceRect uses a top-left origin while AppKit's desktop coordinates are
        // bottom-left. Translate the vertical origin before cursor normalization.
        return CaptureDesktopRect(x: frame.x + sourceRect.x,
                                  y: frame.y + Double(display.heightInPoints) - sourceRect.y - sourceRect.height,
                                  width: sourceRect.width, height: sourceRect.height)
    }
}
