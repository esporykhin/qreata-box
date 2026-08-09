import CoreGraphics
import EditModel

/// Pure geometry for laying out the timeline: converts between edited-timeline
/// seconds and horizontal pixel positions, and lays out segment/zoom-badge rects.
/// No SwiftUI dependency — fully unit-testable, covered by the coverage gate.
public struct TimelineGeometry {
    public let editedDuration: Double
    public let width: CGFloat

    public init(editedDuration: Double, width: CGFloat) {
        self.editedDuration = editedDuration
        self.width = width
    }

    /// Whether this geometry can produce a non-degenerate mapping. Both a zero
    /// (or negative) duration and a zero (or negative) width collapse every
    /// position to a single point, so callers short-circuit to 0/empty rather
    /// than dividing by zero.
    private var isDegenerate: Bool { editedDuration <= 0 || width <= 0 }

    /// Pixel x-position for an edited-timeline time, clamped to `0...editedDuration`.
    public func x(forEdited t: Double) -> CGFloat {
        guard !isDegenerate else { return 0 }
        let clamped = min(max(t, 0), editedDuration)
        return CGFloat(clamped / editedDuration) * width
    }

    /// Edited-timeline time for a pixel x-position, clamped to `0...width`.
    public func editedTime(forX x: CGFloat) -> Double {
        guard !isDegenerate else { return 0 }
        let clamped = min(max(x, 0), width)
        return Double(clamped / width) * editedDuration
    }

    /// Lays segments out sequentially in edited-timeline scale: each segment's
    /// edited length is `end - start`, and segments are placed back to back
    /// starting at edited time 0 (there are no gaps between edited segments —
    /// cuts are what created the gaps in source time in the first place).
    public func segmentRects(segments: [EditSegment], height: CGFloat) -> [(id: String, rect: CGRect)] {
        guard !isDegenerate else { return [] }
        var cursor: Double = 0
        return segments.map { segment in
            let length = segment.end - segment.start
            let startX = x(forEdited: cursor)
            let endX = x(forEdited: cursor + length)
            cursor += length
            return (id: segment.id, rect: CGRect(x: startX, y: 0, width: endX - startX, height: height))
        }
    }

    /// Converts zoom regions (whose `startTime`/`endTime` are source-timeline
    /// times) into edited-timeline rects via `Timeline.editedTime(forSource:)`.
    /// A region that falls entirely inside a cut segment maps its start and end
    /// to the same edited point (see `Timeline.editedTime`), collapsing to zero
    /// width — those are excluded rather than returned as invisible badges.
    public func zoomBadgeRects(regions: [ZoomRegion], segments: [EditSegment],
                               height: CGFloat) -> [(id: String, rect: CGRect)] {
        guard !isDegenerate else { return [] }
        return regions.compactMap { region in
            let editedStart = Timeline.editedTime(forSource: region.startTime, in: segments)
            let editedEnd = Timeline.editedTime(forSource: region.endTime, in: segments)
            guard editedEnd > editedStart else { return nil }
            let startX = x(forEdited: editedStart)
            let endX = x(forEdited: editedEnd)
            return (id: region.id, rect: CGRect(x: startX, y: 0, width: endX - startX, height: height))
        }
    }
}
