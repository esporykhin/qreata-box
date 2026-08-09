import EditModel

public struct CursorEventAccumulator {
    private var events: [CursorEvent] = []
    private var lastMoveT: Double?
    private let moveSampleInterval: Double

    public init(moveSampleInterval: Double = 1.0 / 60.0) {
        self.moveSampleInterval = moveSampleInterval
    }

    public var timeline: CursorTimeline { CursorTimeline(events: events) }

    public mutating func recordMove(t: Double, x: Double, y: Double) {
        guard shouldSampleMove(at: t) else { return }
        lastMoveT = t
        events.append(CursorEvent(t: t, x: clamp01(x), y: clamp01(y), type: .move))
    }

    public mutating func recordClick(t: Double, x: Double, y: Double, down: Bool) {
        events.append(CursorEvent(t: t, x: clamp01(x), y: clamp01(y),
                                  type: down ? .down : .up))
    }

    public mutating func recordKey(t: Double) {
        events.append(CursorEvent(t: t, x: 0, y: 0, type: .key))
    }

    private func shouldSampleMove(at t: Double) -> Bool {
        guard let last = lastMoveT else { return true }
        return t - last >= moveSampleInterval
    }

    private func clamp01(_ v: Double) -> Double { min(1, max(0, v)) }
}
