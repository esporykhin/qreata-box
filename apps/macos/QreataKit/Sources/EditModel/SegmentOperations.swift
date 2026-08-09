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
        out[idx] = EditSegment(id: seg.id, start: seg.start, end: source)
        out.insert(EditSegment(id: newId(), start: source, end: seg.end), at: idx + 1)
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
        out[idx] = EditSegment(id: id, start: newStart, end: newEnd)
        return out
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
