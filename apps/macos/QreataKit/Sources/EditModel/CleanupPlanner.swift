import Foundation

/// Reconciles a batch of cleanup candidate ranges (silence/filler-word detections,
/// computed once against the full untouched recording) against the edit's *current*
/// kept segments, so a re-run after some ranges were already removed doesn't recount
/// spans that no longer exist. Pure — no dependency on `EditSegment`'s own operations
/// beyond reading `start`/`end`.
public enum CleanupPlanner {
    /// Clips every `ranges` entry to the portions of it that still fall inside `segments`
    /// (source time, half-open `[start, end)` like every other segment overlap in
    /// `EditModel`). A candidate range entirely inside an already-removed gap between
    /// segments drops out; one that straddles a cut boundary is split into the surviving
    /// pieces. Order of `segments` doesn't matter; the result is sorted by start time.
    public static func remaining(ranges: [TimeRange], segments: [EditSegment]) -> [TimeRange] {
        let clipped = ranges.flatMap { range -> [TimeRange] in
            guard range.end > range.start else { return [] }
            return segments.compactMap { segment -> TimeRange? in
                let start = max(range.start, segment.start)
                let end = min(range.end, segment.end)
                guard end > start else { return nil }
                return TimeRange(start: start, end: end)
            }
        }
        return clipped.sorted { $0.start < $1.start }
    }
}
