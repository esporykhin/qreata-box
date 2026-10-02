import Foundation

public enum SegmentOperations {
    public static func split(_ segments: [EditSegment], atEdited t: Double,
                             newId: () -> String) -> [EditSegment]? {
        let source = Timeline.sourceTime(forEdited: t, in: segments)
        guard let idx = segments.firstIndex(where: { source > $0.start && source < $0.end })
        else { return nil }
        let seg = segments[idx]
        guard isLongEnough(seg.start, source), isLongEnough(source, seg.end) else { return nil }
        var out = segments
        out[idx] = EditSegment(id: seg.id, start: seg.start, end: source, speed: seg.speed, muted: seg.muted)
        out.insert(EditSegment(id: newId(), start: source, end: seg.end, speed: seg.speed, muted: seg.muted), at: idx + 1)
        return out
    }

    public static func delete(_ segments: [EditSegment], id: String) -> [EditSegment]? {
        guard segments.count > 1, segments.contains(where: { $0.id == id }) else { return nil }
        return segments.filter { $0.id != id }
    }

    public static func trim(_ segments: [EditSegment], id: String,
                            newStart: Double, newEnd: Double) -> [EditSegment]? {
        guard let idx = segments.firstIndex(where: { $0.id == id }),
              newStart >= 0, isLongEnough(newStart, newEnd),
              fits(segments, idx: idx, start: newStart, end: newEnd) else { return nil }
        var out = segments
        let original = segments[idx]
        out[idx] = EditSegment(id: id, start: newStart, end: newEnd, speed: original.speed, muted: original.muted)
        return out
    }

    /// Removes source-time ranges from the editable segments. The first surviving
    /// fragment keeps its original id; additional fragments receive fresh ids.
    public static func removing(_ ranges: [TimeRange], from segments: [EditSegment],
                                newId: () -> String) -> [EditSegment]? {
        let cuts = normalized(ranges)
        guard !cuts.isEmpty else { return nil }

        let output = segments.flatMap { fragments(of: $0, removing: cuts, newId: newId) }
        guard !output.isEmpty, output != segments else { return nil }
        return output
    }

    private static func normalized(_ ranges: [TimeRange]) -> [TimeRange] {
        let valid = ranges
            .filter { $0.start.isFinite && $0.end.isFinite && $0.end > $0.start }
            .sorted { $0.start < $1.start }
        return valid.reduce(into: []) { merged, range in
            guard let last = merged.last, range.start <= last.end else {
                merged.append(range)
                return
            }
            merged[merged.count - 1].end = max(last.end, range.end)
        }
    }

    private static func fragments(of segment: EditSegment, removing cuts: [TimeRange],
                                  newId: () -> String) -> [EditSegment] {
        guard !intersecting(cuts, segment: segment).isEmpty else { return [segment] }
        var cursor = segment.start
        var intervals: [(Double, Double)] = []

        for cut in intersecting(cuts, segment: segment) {
            appendIfLongEnough(start: cursor, end: min(cut.start, segment.end), to: &intervals)
            cursor = max(cursor, cut.end)
            if cursor >= segment.end { break }
        }
        appendIfLongEnough(start: cursor, end: segment.end, to: &intervals)

        return intervals.enumerated().map { index, interval in
            EditSegment(id: index == 0 ? segment.id : newId(), start: interval.0, end: interval.1,
                        speed: segment.speed, muted: segment.muted)
        }
    }

    private static func intersecting(_ cuts: [TimeRange], segment: EditSegment) -> [TimeRange] {
        cuts.filter { $0.end > segment.start && $0.start < segment.end }
    }

    private static func appendIfLongEnough(start: Double, end: Double,
                                           to intervals: inout [(Double, Double)]) {
        guard isLongEnough(start, end) else { return }
        intervals.append((start, end))
    }

    static func isLongEnough(_ start: Double, _ end: Double) -> Bool {
        end - start >= Timeline.minSegmentLength
    }

    static func fits(_ segments: [EditSegment], idx: Int, start: Double, end: Double) -> Bool {
        let prevEnd = idx > 0 ? segments[idx - 1].end : 0
        let nextStart = idx < segments.count - 1 ? segments[idx + 1].start : .infinity
        return start >= prevEnd && end <= nextStart
    }
}
