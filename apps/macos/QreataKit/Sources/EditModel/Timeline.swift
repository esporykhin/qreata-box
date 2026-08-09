import Foundation

public enum Timeline {
    public static let minSegmentLength: Double = 0.5

    public static func editedDuration(_ segments: [EditSegment]) -> Double {
        segments.reduce(0) { $0 + ($1.end - $1.start) }
    }

    public static func sourceTime(forEdited t: Double, in segments: [EditSegment]) -> Double {
        var remaining = max(0, t)
        for seg in segments {
            let len = seg.end - seg.start
            if remaining < len { return seg.start + remaining }
            remaining -= len
        }
        return segments.last?.end ?? 0
    }

    public static func editedTime(forSource t: Double, in segments: [EditSegment]) -> Double {
        var accumulated: Double = 0
        for seg in segments {
            if t < seg.start { return accumulated }
            if t < seg.end { return accumulated + (t - seg.start) }
            accumulated += seg.end - seg.start
        }
        return accumulated
    }
}
