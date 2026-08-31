import EditModel
import Foundation

/// Maps a `Transcript` (stored in **session time** — see `Transcript.swift`) onto the
/// edited timeline, dropping the parts of any segment that fall inside a cut and
/// clipping the parts that straddle a cut boundary to what's actually kept. Pure
/// wrapper around `EditModel.Timeline`'s existing session/edited conversion — the same
/// one `PlayerController`/`RenderPlan` use — so cut handling stays in one place.
///
/// A transcript segment that spans a cut (starts before it, ends after it) produces one
/// output segment per kept `EditSegment` it overlaps, each carrying the *same* source
/// text (there's no word-level alignment to split the text by), placed at its own
/// mapped edited-time position. Two pieces of one spoken sentence that got cut apart
/// this way will show up twice in the transcript panel, once per surviving location —
/// preferable to silently dropping one half or merging non-adjacent edited times.
public enum TranscriptMapper {
    /// Keeps source-time coordinates (needed by word cuts/seeking), but filters and orders
    /// transcript content by the current edited segment order. This makes an append-only
    /// Replace Take appear at the position it replaced while the superseded words vanish.
    public static func visibleSourceSegments(_ transcript: Transcript,
                                             segments: [EditSegment]) -> [TranscriptSegment] {
        segments.flatMap { editSegment in
            transcript.segments.compactMap { transcriptSegment in
                let overlapStart = max(transcriptSegment.start, editSegment.start)
                let overlapEnd = min(transcriptSegment.end, editSegment.end)
                guard overlapStart < overlapEnd else { return nil }

                if let words = transcriptSegment.words, !words.isEmpty {
                    let visibleWords = words.filter { word in
                        let midpoint = (word.start + word.end) / 2
                        return midpoint >= editSegment.start && midpoint < editSegment.end
                    }
                    guard let first = visibleWords.first, let last = visibleWords.last else { return nil }
                    return TranscriptSegment(start: first.start, end: last.end,
                                             text: visibleWords.map(\.text).joined(separator: " "),
                                             words: visibleWords)
                }
                return TranscriptSegment(start: overlapStart, end: overlapEnd,
                                         text: transcriptSegment.text)
            }
        }
    }

    public static func editedSegments(_ transcript: Transcript, segments: [EditSegment]) -> [TranscriptSegment] {
        var result: [TranscriptSegment] = []
        for segment in transcript.segments {
            for editSegment in segments {
                let overlapStart = max(segment.start, editSegment.start)
                let overlapEnd = min(segment.end, editSegment.end)
                guard overlapStart < overlapEnd else { continue }

                let editedStart = Timeline.editedTime(forSource: overlapStart, in: segments)
                let editedEnd = Timeline.editedTime(forSource: overlapEnd, in: segments)
                guard editedEnd > editedStart else { continue }

                result.append(TranscriptSegment(start: editedStart, end: editedEnd, text: segment.text))
            }
        }
        return result.sorted { $0.start < $1.start }
    }
}
