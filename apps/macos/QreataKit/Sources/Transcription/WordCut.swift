import EditModel
import Foundation

/// Pure strike-word-to-cut logic: which words currently read as "cut" (derived from the
/// live `EditSegment` list, so undo automatically un-strikes them — nothing about a word
/// being struck is stored anywhere of its own), and what source-time ranges to remove
/// when the user cuts a set of selected words.
public enum WordCut {
    /// A word is visible iff its midpoint (source time) lies inside one of the current
    /// edit segments — half-open `[start, end)`, matching `SegmentOperations`'s own
    /// overlap convention. A word whose midpoint lands exactly on a cut boundary reads as
    /// cut (not visible), since `end` is exclusive.
    public static func isVisible(word: TranscriptWord, segments: [EditSegment]) -> Bool {
        let midpoint = (word.start + word.end) / 2
        return segments.contains { midpoint >= $0.start && midpoint < $0.end }
    }

    /// Ranges to remove for a set of selected words: each word's `[start, end]` grows by
    /// `padding` on both sides (clamped at 0 so it never goes negative), then overlapping/
    /// touching padded ranges merge into one — the same merge shape
    /// `SegmentOperations.removing` already applies to its own cut list, kept separate
    /// here since this operates on `TranscriptWord`s, not pre-built `TimeRange`s. Order of
    /// `words` doesn't matter; the result is sorted by start time.
    public static func removalRanges(words: [TranscriptWord], padding: Double) -> [TimeRange] {
        let padded = words
            .map { TimeRange(start: max(0, $0.start - padding), end: $0.end + padding) }
            .sorted { $0.start < $1.start }

        return padded.reduce(into: []) { merged, range in
            guard let last = merged.last, range.start <= last.end else {
                merged.append(range)
                return
            }
            merged[merged.count - 1] = TimeRange(start: last.start, end: max(last.end, range.end))
        }
    }
}
