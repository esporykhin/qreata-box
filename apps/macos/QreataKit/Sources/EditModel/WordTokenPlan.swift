import CoreGraphics
import Foundation

/// Word-chip layout for the transcript lane, v1. Precise per-word timestamps don't exist
/// yet (they arrive in a later task) — until then, each transcript segment's words are
/// laid out as equal-width slices proportional to that *segment's* edited-time span, not
/// real per-word timing. A segment whose edited span collapses to zero width (it falls
/// entirely inside a cut region) produces no chips at all, so cut-out speech never shows
/// tokens. Pure — no SwiftUI/AVFoundation dependency, fully unit-testable and covered by
/// EditModel's coverage gate; the only thing a later task needs to change to add real
/// per-word timing is how `SegmentInput`s are produced, not this layout math.
public enum WordTokenPlan {
    /// One transcript segment in session/source time — mirrors `Transcription.TranscriptSegment`
    /// field-for-field without EditModel depending on the `Transcription` module (dependency
    /// direction: `Transcription` depends on `EditModel`, never the reverse).
    public struct SegmentInput: Equatable {
        public let start: Double
        public let end: Double
        public let text: String

        public init(start: Double, end: Double, text: String) {
            self.start = start
            self.end = end
            self.text = text
        }
    }

    /// One word chip's draw rect (same pixel space `TimelineGeometry`/`FilmstripPlan`
    /// use — `x`/`width` only, callers supply a fixed lane height) and the edited-timeline
    /// time tapping it should seek to (the chip's own midpoint).
    public struct Chip: Equatable {
        public let text: String
        public let x: CGFloat
        public let width: CGFloat
        public let seekEditedTime: Double

        public init(text: String, x: CGFloat, width: CGFloat, seekEditedTime: Double) {
            self.text = text
            self.x = x
            self.width = width
            self.seekEditedTime = seekEditedTime
        }
    }

    /// Lays out chips for every input segment. `editSegments` is the current cut list,
    /// used (via `Timeline.editedTime(forSource:in:)`) to map each segment's session
    /// start/end into edited time — this is what makes a fully-cut segment disappear and
    /// a partially-cut one shrink to just its surviving span. `xForEdited` is the same
    /// edited-time → pixel mapping `TimelineGeometry.x(forEdited:)` provides, passed as a
    /// closure rather than the concrete `TimelineGeometry` type since EditModel has no
    /// dependency on the QreataApp target that type lives in.
    public static func chips(segments: [SegmentInput], editSegments: [EditSegment],
                             xForEdited: (Double) -> CGFloat) -> [Chip] {
        var result: [Chip] = []

        for segment in segments {
            let editedStart = Timeline.editedTime(forSource: segment.start, in: editSegments)
            let editedEnd = Timeline.editedTime(forSource: segment.end, in: editSegments)
            guard editedEnd > editedStart else { continue }

            let words = segment.text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard !words.isEmpty else { continue }

            let xStart = xForEdited(editedStart)
            let xEnd = xForEdited(editedEnd)
            guard xEnd > xStart else { continue }

            let wordCount = Double(words.count)
            let wordPixelWidth = (xEnd - xStart) / CGFloat(wordCount)
            let wordEditedSpan = (editedEnd - editedStart) / wordCount

            for (index, word) in words.enumerated() {
                let chipX = xStart + wordPixelWidth * CGFloat(index)
                let midEdited = editedStart + wordEditedSpan * (Double(index) + 0.5)
                result.append(Chip(text: word, x: chipX, width: wordPixelWidth, seekEditedTime: midEdited))
            }
        }

        return result
    }
}
