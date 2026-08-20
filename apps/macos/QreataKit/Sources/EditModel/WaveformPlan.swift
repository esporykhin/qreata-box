import Foundation

/// Pure waveform math for the timeline's waveform lane: turns raw mono samples into a
/// small array of normalized [0,1] peak buckets fit for drawing bars, and maps a
/// session-time window onto the sample-index range of the (downsampled) mic file that
/// window covers. No AVFoundation dependency — actually reading/decoding `mic.m4a` lives
/// in `QreataApp/MicSampleReaderLive.swift` (coverage-exempt); this type is fully
/// unit-testable and covered by EditModel's coverage gate.
public enum WaveformPlan {
    /// Downsamples `samples` into `bucketCount` peaks: each bucket takes `max(abs(x))`
    /// over its slice of `samples` (never an average — an average would flatten transient
    /// spikes a peak-meter-style waveform should show), then every bucket is normalized
    /// against the single loudest bucket so the tallest bar always reads as full-height.
    /// `bucketCount <= 0` returns an empty array; an empty `samples` (or a `samples` whose
    /// single loudest bucket is exactly 0 — all-silence) returns `bucketCount` zeros
    /// rather than dividing by zero.
    public static func buckets(samples: [Float], bucketCount: Int) -> [Float] {
        guard bucketCount > 0 else { return [] }
        guard !samples.isEmpty else { return [Float](repeating: 0, count: bucketCount) }

        let n = samples.count
        var peaks = [Float](repeating: 0, count: bucketCount)
        for i in 0..<bucketCount {
            let startIdx = (i * n) / bucketCount
            let endIdx = ((i + 1) * n) / bucketCount
            guard startIdx < endIdx else { continue }
            var maxAbs: Float = 0
            for j in startIdx..<endIdx {
                maxAbs = max(maxAbs, abs(samples[j]))
            }
            peaks[i] = maxAbs
        }

        let globalPeak = peaks.max() ?? 0
        guard globalPeak > 0 else { return [Float](repeating: 0, count: bucketCount) }
        return peaks.map { $0 / globalPeak }
    }

    /// Maps a session-time window (`sessionStart..<sessionEnd`) onto the index range of a
    /// mic-file sample array recorded at `sampleRate` — mirrors `PlayerController`'s own
    /// session-time → file-time conversion (`fileTime = sessionTime + micLeadIn`, see its
    /// type doc comment): a negative `micLeadIn` is valid (the mic file's content starts
    /// after session zero), so only the resulting **file time**, never `micLeadIn` itself,
    /// is clamped to `>= 0`. The returned range is always clamped into `0...totalSamples`
    /// and never has `upperBound < lowerBound`, so callers can slice `samples[range]`
    /// unconditionally.
    public static func sampleRange(sessionStart: Double, sessionEnd: Double, micLeadIn: Double,
                                   sampleRate: Double, totalSamples: Int) -> Range<Int> {
        guard totalSamples > 0, sampleRate > 0, sessionEnd > sessionStart else { return 0..<0 }

        let fileStart = max(0, sessionStart + micLeadIn)
        let fileEnd = max(0, sessionEnd + micLeadIn)
        let rawStart = Int((fileStart * sampleRate).rounded(.down))
        let rawEnd = Int((fileEnd * sampleRate).rounded(.up))

        let clampedStart = min(max(rawStart, 0), totalSamples)
        let clampedEnd = min(max(rawEnd, clampedStart), totalSamples)
        return clampedStart..<clampedEnd
    }
}
