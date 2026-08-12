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
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return TranscriptSegment(start: segment.start, end: segment.end, text: text)
        }
        guard !trimmed.isEmpty else { return [] }

        var result: [TranscriptSegment] = []
        for segment in trimmed {
            if let last = result.last, (last.end - last.start) < minSegmentDuration {
                result[result.count - 1] = TranscriptSegment(start: last.start, end: segment.end,
                                                              text: "\(last.text) \(segment.text)")
            } else {
                result.append(segment)
            }
        }

        if result.count > 1, let last = result.last, (last.end - last.start) < minSegmentDuration {
            let previous = result[result.count - 2]
            let merged = TranscriptSegment(start: previous.start, end: last.end,
                                           text: "\(previous.text) \(last.text)")
            result.removeLast(2)
            result.append(merged)
        }
        return result
    }
}
