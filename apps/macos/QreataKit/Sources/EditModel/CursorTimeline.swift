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
    public private(set) var events: [CursorEvent]

    public init(events: [CursorEvent]) {
        // Recording is chronological, but imported/older timelines need the same
        // invariant for the binary searches below. Preserve order at equal times.
        self.events = events.enumerated()
            .filter { $0.element.t.isFinite }
            .sorted { lhs, rhs in
                lhs.element.t == rhs.element.t ? lhs.offset < rhs.offset : lhs.element.t < rhs.element.t
            }
            .map(\.element)
    }

    private enum CodingKeys: String, CodingKey { case events }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(events: try values.decode([CursorEvent].self, forKey: .events))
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
        guard t.isFinite else { return nil }
        let boundary = firstEventIndex(atOrAfter: t)
        var previous = boundary - 1
        while previous >= 0, events[previous].type == .key { previous -= 1 }
        var next = boundary
        while next < events.count, events[next].type == .key { next += 1 }
        if previous < 0, next < events.count { return (events[next].x, events[next].y) }
        if next >= events.count, previous >= 0 { return (events[previous].x, events[previous].y) }
        guard previous >= 0, next < events.count else { return nil }
        return Self.interpolate(between: events[previous], and: events[next], at: t)
    }

    /// `down` events within `range`, inclusive of both endpoints.
    public func clicks(in range: TimeRange) -> [CursorEvent] {
        guard range.start.isFinite, range.end.isFinite, range.end >= range.start else { return [] }
        var index = firstEventIndex(atOrAfter: range.start)
        var result: [CursorEvent] = []
        while index < events.count, events[index].t <= range.end {
            if events[index].type == .down { result.append(events[index]) }
            index += 1
        }
        return result
    }

    private func firstEventIndex(atOrAfter time: Double) -> Int {
        var lower = 0
        var upper = events.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if events[middle].t < time { lower = middle + 1 } else { upper = middle }
        }
        return lower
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
