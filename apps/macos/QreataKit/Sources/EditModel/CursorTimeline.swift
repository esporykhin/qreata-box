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

    static func interpolate(between a: CursorEvent, and b: CursorEvent, at t: Double) -> (x: Double, y: Double) {
        guard b.t > a.t else { return (b.x, b.y) }
        let progress = (t - a.t) / (b.t - a.t)
        return (a.x + (b.x - a.x) * progress, a.y + (b.y - a.y) * progress)
    }
}
