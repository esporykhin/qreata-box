import CoreGraphics
import EditModel

/// Pure geometry for the segment track's filmstrip: which thumbnail frames to draw, at
/// what x/width, for which file time — for the currently-visible track width. No
/// SwiftUI/AVFoundation dependency (fully unit-testable, covered by the coverage gate);
/// the actual image generation/caching lives in `FilmstripCacheLive`.
///
/// A segment's edited-timeline span (from `TimelineGeometry.segmentRects`) is sliced into
/// fixed-width thumbnail slots left-to-right; each slot's sample point (its horizontal
/// midpoint) is mapped back through the *same segment* to a source/session time — never
/// through `Timeline.sourceTime(forEdited:in:)` against the whole segment list, since a
/// slot that sits exactly on a segment boundary could otherwise resolve into the
/// neighboring segment. That source time is then shifted by `leadIn` (the screen track's
/// own session-time offset — see `PlayerController`'s type doc comment) to land on the
/// screen.mp4 file time `AVAssetImageGenerator` actually needs, and clamped to `>= 0`
/// exactly like `PlayerController`'s own seeks.
public enum FilmstripPlan {
    /// One thumbnail's draw rect (in the same pixel space as `TimelineGeometry`'s output)
    /// and the screen.mp4 file time it should be generated from.
    public struct Thumbnail: Equatable {
        public let x: CGFloat
        public let width: CGFloat
        public let fileTime: Double

        public init(x: CGFloat, width: CGFloat, fileTime: Double) {
            self.x = x
            self.width = width
            self.fileTime = fileTime
        }
    }

    /// One segment's filmstrip: which segment it belongs to (so the view can clip it to
    /// that segment's own rounded rect) plus its thumbnail slots left-to-right.
    public struct SegmentStrip: Equatable {
        public let segmentID: String
        public let thumbnails: [Thumbnail]

        public init(segmentID: String, thumbnails: [Thumbnail]) {
            self.segmentID = segmentID
            self.thumbnails = thumbnails
        }
    }

    /// Lays out thumbnail slots for every segment. `thumbWidth` must be `> 0` (typically
    /// `trackHeight * thumbnail aspect ratio`, computed by the caller); segments that are
    /// degenerate under `geometry` (zero pixel width, e.g. `editedDuration`/`width` is
    /// zero) or have zero source length produce an empty slot list rather than being
    /// skipped outright, so callers can still zip 1:1 against `segments`.
    public static func thumbnails(segments: [EditSegment], geometry: TimelineGeometry,
                                  trackHeight: CGFloat, thumbWidth: CGFloat,
                                  leadIn: Double) -> [SegmentStrip] {
        guard thumbWidth > 0 else {
            return segments.map { SegmentStrip(segmentID: $0.id, thumbnails: []) }
        }

        let rects = geometry.segmentRects(segments: segments, height: trackHeight)
        var rectsByID: [String: CGRect] = [:]
        for item in rects { rectsByID[item.id] = item.rect }

        var editedCursor: Double = 0
        return segments.map { segment in
            let segLength = segment.end - segment.start
            let editedLength = segment.editedDuration
            let editedSegStart = editedCursor
            editedCursor += max(editedLength, 0)

            guard let rect = rectsByID[segment.id], rect.width > 0, segLength > 0 else {
                return SegmentStrip(segmentID: segment.id, thumbnails: [])
            }

            let count = max(1, Int((rect.width / thumbWidth).rounded(.up)))
            var thumbs: [Thumbnail] = []
            thumbs.reserveCapacity(count)
            for i in 0..<count {
                let slotX = rect.minX + CGFloat(i) * thumbWidth
                let slotWidth = min(thumbWidth, rect.maxX - slotX)
                guard slotWidth > 0 else { continue }

                let sampleX = slotX + slotWidth / 2
                let editedTime = geometry.editedTime(forX: sampleX)
                let fraction = min(max((editedTime - editedSegStart) / editedLength, 0), 1)
                let sourceTime = segment.start + fraction * segLength
                let fileTime = max(0, sourceTime + leadIn)
                thumbs.append(Thumbnail(x: slotX, width: slotWidth, fileTime: fileTime))
            }
            return SegmentStrip(segmentID: segment.id, thumbnails: thumbs)
        }
    }
}
