import Foundation

/// Pure cleanup pass over raw ASR output: trims whitespace, drops empty pieces, and
/// merges fragments shorter than `minSegmentDuration` into their neighbor so the
/// transcript panel doesn't show a wall of half-word blips. On-device speech engines
/// (word-level `SFTranscriptionSegment`s, or short ggml/CoreML chunks) routinely emit
/// sub-second pieces; this turns them into readable, phrase-sized segments without
/// touching timestamps beyond what merging requires.
public enum SegmentPostProcessing {
    public static let minSegmentDuration: Double = 0.4

    /// Merges every fragment shorter than `minSegmentDuration` forward into the segment
    /// that follows it (concatenating text, extending the end time to the follower's
    /// end). A short fragment with no follower (i.e. it's last) merges backward into the
    /// segment before it instead. Whitespace-only/empty fragments are dropped before any
    /// merging happens, so they never "absorb" a neighbor's duration.
    public static func process(_ raw: [TranscriptSegment]) -> [TranscriptSegment] {
        let trimmed: [TranscriptSegment] = raw.compactMap { segment in
            let text = stripSpecialTokens(segment.text).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return TranscriptSegment(start: segment.start, end: segment.end, text: text, words: segment.words)
        }
        guard !trimmed.isEmpty else { return [] }

        var result: [TranscriptSegment] = []
        for segment in trimmed {
            if let last = result.last, (last.end - last.start) < minSegmentDuration {
                result[result.count - 1] = merge(last, segment)
            } else {
                result.append(segment)
            }
        }

        if result.count > 1, let last = result.last, (last.end - last.start) < minSegmentDuration {
            let previous = result[result.count - 2]
            let merged = merge(previous, last)
            result.removeLast(2)
            result.append(merged)
        }
        return result
    }

    /// Combines two adjacent segments into one, concatenating text and `words` (when
    /// either side carries word timings — the other side's missing words are simply
    /// treated as none, rather than forcing the merged segment back to `words == nil`).
    private static func merge(_ first: TranscriptSegment, _ second: TranscriptSegment) -> TranscriptSegment {
        let words: [TranscriptWord]?
        if first.words == nil, second.words == nil {
            words = nil
        } else {
            words = (first.words ?? []) + (second.words ?? [])
        }
        return TranscriptSegment(start: first.start, end: second.end,
                                 text: "\(first.text) \(second.text)", words: words)
    }

    /// Removes Whisper control markers (`<|ru|>`, `<|0.00|>`, `<|endoftext|>`, …) from a
    /// segment's text. The engine already asks WhisperKit to skip them, but a decoder that
    /// emits them anyway must never leak markup into the transcript panel — so this runs
    /// unconditionally as the second line of defence.
    static func stripSpecialTokens(_ text: String) -> String {
        var result = ""
        var depth = 0
        var index = text.startIndex
        while index < text.endIndex {
            if text[index...].hasPrefix("<|") {
                depth += 1
                index = text.index(index, offsetBy: 2)
            } else if depth > 0, text[index...].hasPrefix("|>") {
                depth -= 1
                index = text.index(index, offsetBy: 2)
            } else {
                if depth == 0 { result.append(text[index]) }
                index = text.index(after: index)
            }
        }
        return result
    }
}
