import Foundation

public enum Timeline {
    public static let minSegmentLength: Double = 0.5

    public static func editedDuration(_ segments: [EditSegment]) -> Double {
        segments.reduce(0) { $0 + $1.editedDuration }
    }

    public static func sourceTime(forEdited t: Double, in segments: [EditSegment]) -> Double {
        guard let position = editedPosition(t, in: segments) else { return segments.last?.end ?? 0 }
        return position.segment.start + position.offset * EditSegment.clampedSpeed(position.segment.speed)
    }

    public static func editedTime(forSource t: Double, in segments: [EditSegment]) -> Double {
        var accumulated: Double = 0
        for seg in segments {
            if t < seg.start { return accumulated }
            if t < seg.end { return accumulated + (t - seg.start) / EditSegment.clampedSpeed(seg.speed) }
            accumulated += seg.editedDuration
        }
        return accumulated
    }

    public static func segment(atEdited t: Double, in segments: [EditSegment]) -> EditSegment? {
        editedPosition(t, in: segments)?.segment ?? segments.last
    }

    /// A boundary belongs to the following segment. Compare accumulated endpoints,
    /// rather than repeatedly subtracting durations: subtracting loses precision and
    /// can turn an exact cut boundary into the final instant of the previous segment.
    /// The nanosecond tolerance covers rounding in callers without skipping a frame.
    private static func editedPosition(_ t: Double, in segments: [EditSegment])
        -> (segment: EditSegment, offset: Double)? {
        let time = max(0, t)
        var start = 0.0
        for segment in segments {
            let end = start + segment.editedDuration
            if time < end - 1e-9 {
                return (segment, max(0, time - start))
            }
            start = end
        }
        return nil
    }
}
