import Foundation

/// Energy-based silence detection over waveform buckets — the same downsampled mono
/// `Float` PCM pipeline `WaveformPlan` draws from (`MicSampleReaderLive`, ~33Hz peak
/// buckets), so no separate audio read is needed for the cleanup panel. Pure/testable:
/// no AVFoundation dependency, only array math + the same session-time ↔ file-time
/// conversion `WaveformPlan.sampleRange` already uses (`fileTime = sessionTime +
/// micLeadIn`; only the resulting file time is clamped to `>= 0`, never `micLeadIn`
/// itself).
public enum SilenceDetector {
    public struct Settings: Equatable {
        /// A sample bucket reads as silent when `abs(value) < threshold`. Buckets are
        /// already peak (`max(abs(x))`) values from `MicSampleReaderLive`, not raw PCM —
        /// this is compared directly against them, no extra normalization.
        public var threshold: Float
        /// Minimum length (seconds, before `edgePadding` shrink) a run of silent buckets
        /// must span to be reported at all — short pauses between words are not silences
        /// worth cutting.
        public var minDuration: Double
        /// Both ends of a reported silence range are pulled inward by this many seconds
        /// so removing it doesn't clip the tail/head of the speech bordering it.
        public var edgePadding: Double

        public init(threshold: Float = 0.06, minDuration: Double = 0.8, edgePadding: Double = 0.12) {
            self.threshold = threshold
            self.minDuration = minDuration
            self.edgePadding = edgePadding
        }
    }

    /// `samples` are the mic file's own downsampled peak buckets at `sampleRate` Hz
    /// (file time, bucket `i` == file time `i / sampleRate`); `micLeadIn`/`duration`
    /// convert that into the session/source-time coordinate `EditSegment`s and
    /// `TranscriptSegment`s already share. Returns merged silence ranges in that
    /// source-time coordinate, each spanning `>= minDuration` before the `edgePadding`
    /// shrink, clamped into `0...duration`. A degenerate input (`samples` empty,
    /// `sampleRate <= 0`, or `duration <= 0`) returns no ranges.
    public static func ranges(samples: [Float], sampleRate: Double, micLeadIn: Double,
                              duration: Double, settings: Settings) -> [TimeRange] {
        guard !samples.isEmpty, sampleRate > 0, duration > 0 else { return [] }

        return silentIndexRuns(samples: samples, threshold: settings.threshold).compactMap { run in
            sessionRange(forSampleRun: run, sampleRate: sampleRate, micLeadIn: micLeadIn,
                        duration: duration, settings: settings)
        }
    }

    /// Finds removable pauses from known speech intervals. When word-level transcript
    /// timings exist this is more reliable than a fixed amplitude threshold: microphone
    /// gain varies widely, while recognized words are already expressed in the exact
    /// source-time coordinate used by the editor. Invalid/out-of-bounds intervals are
    /// ignored or clamped, overlaps are merged, and only gaps meeting `minDuration`
    /// before edge padding are returned.
    public static func ranges(speechRanges: [TimeRange], duration: Double,
                              settings: Settings) -> [TimeRange] {
        guard duration.isFinite, duration > 0 else { return [] }

        let sorted = speechRanges.compactMap { range -> TimeRange? in
            guard range.start.isFinite, range.end.isFinite else { return nil }
            let start = min(duration, max(0, range.start))
            let end = min(duration, max(0, range.end))
            guard end > start else { return nil }
            return TimeRange(start: start, end: end)
        }.sorted { lhs, rhs in
            lhs.start == rhs.start ? lhs.end < rhs.end : lhs.start < rhs.start
        }
        guard !sorted.isEmpty else { return [] }

        var merged: [TimeRange] = []
        for range in sorted {
            if let last = merged.last, range.start <= last.end {
                merged[merged.count - 1] = TimeRange(start: last.start, end: max(last.end, range.end))
            } else {
                merged.append(range)
            }
        }

        var result: [TimeRange] = []
        var cursor = 0.0
        for speech in merged {
            appendPaddedGap(start: cursor, end: speech.start, duration: duration,
                            settings: settings, to: &result)
            cursor = max(cursor, speech.end)
        }
        appendPaddedGap(start: cursor, end: duration, duration: duration,
                        settings: settings, to: &result)
        return result
    }

    /// Contiguous runs of buckets whose `abs(value) < threshold`, as half-open
    /// `[startIndex, endIndex)` sample-index pairs. Silence is already contiguous by
    /// construction here (no separate merge pass needed) since a run only ends the
    /// moment a non-silent bucket appears.
    private static func silentIndexRuns(samples: [Float], threshold: Float) -> [(start: Int, end: Int)] {
        var runs: [(start: Int, end: Int)] = []
        var runStart: Int?
        for (index, sample) in samples.enumerated() {
            if abs(sample) < threshold {
                if runStart == nil { runStart = index }
            } else if let start = runStart {
                runs.append((start, index))
                runStart = nil
            }
        }
        if let start = runStart { runs.append((start, samples.count)) }
        return runs
    }

    /// Converts one silent sample-index run into a padded, clamped session-time range,
    /// or `nil` if it's below `minDuration` or the padding shrink leaves nothing.
    private static func sessionRange(forSampleRun run: (start: Int, end: Int), sampleRate: Double,
                                     micLeadIn: Double, duration: Double,
                                     settings: Settings) -> TimeRange? {
        let sessionStart = Double(run.start) / sampleRate - micLeadIn
        let sessionEnd = Double(run.end) / sampleRate - micLeadIn
        guard sessionEnd - sessionStart >= settings.minDuration else { return nil }

        let paddedStart = max(0, sessionStart + settings.edgePadding)
        let paddedEnd = min(duration, sessionEnd - settings.edgePadding)
        guard paddedEnd > paddedStart else { return nil }

        return TimeRange(start: paddedStart, end: paddedEnd)
    }

    private static func appendPaddedGap(start: Double, end: Double, duration: Double,
                                        settings: Settings, to result: inout [TimeRange]) {
        guard end - start >= settings.minDuration else { return }
        let paddedStart = max(0, start + settings.edgePadding)
        let paddedEnd = min(duration, end - settings.edgePadding)
        guard paddedEnd > paddedStart else { return }
        result.append(TimeRange(start: paddedStart, end: paddedEnd))
    }
}
