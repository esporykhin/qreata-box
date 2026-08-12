import AVFoundation
import Foundation

/// Shared on-disk media duration probe, used both by `RecordingSession.stop()`'s automatic
/// sync-check validation and by `MicTrackRecorderLive`/`CameraTrackRecorderLive`'s post-hoc
/// anchor correction/cross-check (see `EditModel.AnchorCorrection`). Mirrors
/// `qreata-smoke`'s own `probeDuration` (kept separate there — the CLI target diagnoses
/// ALREADY-FINALIZED projects from disk and doesn't otherwise depend on this module's
/// internals) — `nil` whenever the file is missing/unreadable/has no loadable duration,
/// never throws: a probe failure must never turn into a recording failure.
public enum MediaDurationProbe {
    public static func duration(at url: URL) async -> Double? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration) else { return nil }
        let seconds = duration.seconds
        guard seconds.isFinite, seconds >= 0 else { return nil }
        return seconds
    }
}
