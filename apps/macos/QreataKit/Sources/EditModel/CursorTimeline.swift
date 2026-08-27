import Foundation

public enum CursorEventType: String, Codable {
    case move, down, up, key
}

public struct CursorEvent: Codable, Equatable {
    public var t: Double
    public var x: Double
    public var y: Double
    public var type: CursorEventType

    public init(t: Double, x: Double, y: Double, type: CursorEventType) {
        self.t = t
        self.x = x
        self.y = y
        self.type = type
    }
}

public struct CursorTimeline: Codable, Equatable {
    public var events: [CursorEvent]

    public init(events: [CursorEvent]) {
        self.events = events
    }

    /// Whether this recording contains an actual mouse-down event. Movement samples are
    /// useful for drawing the cursor, but cannot drive click highlights or click zooms.
    /// Keep this capability in the shared model so the editor controls and automation
    /// agree for legacy `cursor.json` files as well as freshly recorded projects.
    public var hasRecordedClicks: Bool {
        events.contains { $0.type == .down }
    }

    /// Linear interpolation between neighboring positional events (move/down/up).
    /// Clamps to the first/last positional event outside the recorded range.
    public func position(at t: Double) -> (x: Double, y: Double)? {
        let positional = events.filter { $0.type != .key }
        guard let first = positional.first, let last = positional.last else { return nil }
        if t <= first.t { return (first.x, first.y) }
        if t >= last.t { return (last.x, last.y) }
        guard let nextIndex = positional.firstIndex(where: { $0.t >= t }), nextIndex > 0 else {
            return (last.x, last.y)
        }
        return Self.interpolate(between: positional[nextIndex - 1], and: positional[nextIndex], at: t)
    }

    /// `down` events within `range`, inclusive of both endpoints.
    public func clicks(in range: TimeRange) -> [CursorEvent] {
        events.filter { $0.type == .down && $0.t >= range.start && $0.t <= range.end }
    }

    /// Visible click rings for a single source-time instant. This is intentionally the
    /// common semantic layer for SwiftUI preview and Core Image export: both consumers
    /// receive the same click events, radii, alpha and normalized top-left positions.
    /// Keeping the time-window filtering in one place prevents a click from appearing in
    /// the editor but disappearing from the exported movie (or vice versa).
    public func clickHighlights(at sourceTime: Double, size: Double) -> [CursorClickHighlightInstance] {
        guard sourceTime.isFinite else { return [] }
        let window = TimeRange(start: sourceTime - CursorClickHighlight.duration, end: sourceTime)
        return clicks(in: window).compactMap { click in
            guard let visual = CursorClickHighlight.state(elapsedSinceClick: sourceTime - click.t, size: size) else {
                return nil
            }
            return CursorClickHighlightInstance(x: click.x, y: click.y,
                                                radius: visual.radius, alpha: visual.alpha)
        }
    }

    static func interpolate(between a: CursorEvent, and b: CursorEvent, at t: Double) -> (x: Double, y: Double) {
        guard b.t > a.t else { return (b.x, b.y) }
        let progress = (t - a.t) / (b.t - a.t)
        return (a.x + (b.x - a.x) * progress, a.y + (b.y - a.y) * progress)
    }
}

/// One visible frame of a recorded click effect, expressed in the normalized cursor
/// coordinate space (`x`/`y` are top-left-origin 0...1). Renderers only scale/flip this
/// data for their own drawing coordinate system; they do not decide which clicks exist.
public struct CursorClickHighlightInstance: Equatable {
    public let x: Double
    public let y: Double
    public let radius: Double
    public let alpha: Double

    public init(x: Double, y: Double, radius: Double, alpha: Double) {
        self.x = x
        self.y = y
        self.radius = radius
        self.alpha = alpha
    }
}
