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
}
