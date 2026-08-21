import AVFoundation
import Foundation

/// Reads `mic.m4a` into a mono `Float` sample array, downsampled on the fly to ~2000
/// samples per minute of audio (`samplesPerSecond`, ≈33.3 Hz) — enough resolution to draw
/// a waveform lane without holding the file's full sample-accurate PCM in memory. Cached
/// per project (keyed by the mic file's own `URL`, which is unique per project) so
/// repeated waveform redraws/resizes/zoom changes don't re-read the file. `Live` suffix —
/// thin `AVAssetReader` plumbing exercised visually (like `FilmstripCacheLive`), excluded
/// from EditModel's coverage gate. All the *math* that consumes this array — further
/// bucketing for on-screen bars, mapping a session-time window to a sample-index range —
/// is pure and lives in `EditModel.WaveformPlan`.
@MainActor
public final class MicSampleReaderLive: ObservableObject {
    /// Target downsample rate: ~2000 samples per minute ≈ 33.33 Hz. Coarse enough that a
    /// multi-minute recording's whole waveform stays a small in-memory array, fine enough
    /// that `WaveformPlan.buckets` still has real peak variation to draw per on-screen bar.
    /// `nonisolated` (a plain constant, not actor state) so `readSamples` — itself
    /// `nonisolated` to run its decode loop off-main — can read it directly.
    public nonisolated static let samplesPerSecond: Double = 2000.0 / 60.0

    private var cache: [URL: [Float]] = [:]
    private var inFlight: [URL: Task<[Float], Never>] = [:]

    public init() {}

    /// Returns the cached downsampled samples for `url`, generating them (or joining an
    /// identical in-flight read) first if needed. Never throws — a read failure (corrupt/
    /// missing file, no audio track) degrades to an empty array, which `WaveformPlan`
    /// already treats as "nothing to draw" via its all-silence path.
    public func samples(forMicURL url: URL) async -> [Float] {
        if let cached = cache[url] { return cached }
        if let existing = inFlight[url] { return await existing.value }

        let task = Task<[Float], Never> {
            (try? await Self.readSamples(url: url)) ?? []
        }
        inFlight[url] = task
        let result = await task.value
        cache[url] = result
        inFlight[url] = nil
        return result
    }

    /// Decodes `url`'s audio track to mono `Float32` PCM via `AVAssetReader` and
    /// downsamples while streaming — each incoming PCM frame is folded into a running
    /// per-bucket `max(abs(x))` immediately, so the full-rate PCM never sits materialized
    /// in memory at once. `nonisolated` — this is a `static` function touching no actor
    /// state (only its own local `buckets`/`reader`/etc.), so without this annotation it
    /// would still inherit the enclosing `@MainActor` class's isolation and run this
    /// tight `AVAssetReader` decode loop on the main thread, beachballing the UI for the
    /// length of a long recording. `nonisolated` lets it actually run off-main; the
    /// `@Published`-touching caller (`samples(forMicURL:)`) stays on the main actor.
    private static nonisolated func readSamples(url: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return [] }
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else { return [] }

        let reader = try AVAssetReader(asset: asset)
        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVNumberOfChannelsKey: 1
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { return [] }

        let targetCount = max(1, Int((duration * samplesPerSecond).rounded()))
        var buckets = [Float](repeating: 0, count: targetCount)

        // Estimate the raw (pre-downsample) sample rate from the track's own format
        // description so incoming frames can be bucketed as they stream in, without first
        // needing to know the exact total raw frame count.
        let formatDescriptions = try await track.load(.formatDescriptions)
        let rawSampleRate = formatDescriptions.first.flatMap {
            CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mSampleRate
        } ?? 44100
        let estimatedTotalRawSamples = max(1, Int(duration * rawSampleRate))

        var readCount = 0
        while let sampleBuffer = output.copyNextSampleBuffer() {
            guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
            let length = CMBlockBufferGetDataLength(blockBuffer)
            let floatCount = length / MemoryLayout<Float>.size
            guard floatCount > 0 else { continue }
            var floats = [Float](repeating: 0, count: floatCount)
            CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0, dataLength: length, destination: &floats)
            for value in floats {
                let bucket = min(targetCount - 1, (readCount * targetCount) / estimatedTotalRawSamples)
                buckets[bucket] = max(buckets[bucket], abs(value))
                readCount += 1
            }
        }

        return buckets
    }
}
