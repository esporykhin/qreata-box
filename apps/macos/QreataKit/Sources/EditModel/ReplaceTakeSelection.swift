import Foundation

/// A contiguous range selected on the edited timeline and resolved back to the single
/// source segment it belongs to. Replace Take deliberately rejects selections crossing
/// an existing cut: one recorded take must replace one continuous source interval.
public struct ReplaceTakeSelection: Equatable {
    public let segmentID: String
    public let editedRange: TimeRange
    public let sourceRange: TimeRange

    public init(segmentID: String, editedRange: TimeRange, sourceRange: TimeRange) {
        self.segmentID = segmentID
        self.editedRange = editedRange
        self.sourceRange = sourceRange
    }
}

public enum ReplaceTakeSelectionResolver {
    public static func resolve(editedRange: TimeRange, segments: [EditSegment],
                               minimumDuration: Double = Timeline.minSegmentLength) -> ReplaceTakeSelection? {
        guard editedRange.start.isFinite, editedRange.end.isFinite,
              editedRange.start >= 0,
              editedRange.end - editedRange.start >= minimumDuration else { return nil }

        var editedOffset = 0.0
        for segment in segments {
            let duration = segment.editedDuration
            let editedEnd = editedOffset + duration
            if editedRange.start >= editedOffset, editedRange.end <= editedEnd {
                let sourceStart = segment.start + (editedRange.start - editedOffset) * segment.speed
                let sourceEnd = segment.start + (editedRange.end - editedOffset) * segment.speed
                return ReplaceTakeSelection(segmentID: segment.id,
                                            editedRange: editedRange,
                                            sourceRange: TimeRange(start: sourceStart, end: sourceEnd))
            }
            editedOffset = editedEnd
        }
        return nil
    }
}
