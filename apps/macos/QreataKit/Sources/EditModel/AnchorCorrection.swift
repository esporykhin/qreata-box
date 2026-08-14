import Foundation

/// Pure math for post-hoc host-time anchor correction — no AVFoundation, no I/O, so it's
/// directly unit-testable against real measured numbers (see `AnchorCorrectionTests`).
///
/// Root cause this exists for: a track's LIVE anchor (`startedAtHostTime`, stamped by
/// whatever start-of-capture signal that recorder has available — `didStartRecordingTo`
/// for the camera, `AVAudioRecorder.record()`'s return for the mic) can still be stamped
/// meaningfully BEFORE the first sample that actually lands in the file, especially under
/// a warm-started/shared capture session. A live repro (`20260812-145046.qreataproj`, a
/// clean/simultaneous stop across every track) measured exactly this: camera.mp4 was
/// 4.29s shorter than its anchor implied, mic.m4a 0.45s shorter — both are guaranteed
/// desync, not measurement noise.
///
/// The correction: since every track's `stop()` genuinely happens at (very close to) the
/// same host-clock moment (a clean stop is simultaneous by construction — the user hit
/// "stop" once), and a finalized file's ACTUAL duration is known precisely by probing it
/// (`AVAsset.load(.duration)`), working backwards from the stop gives a much more
/// trustworthy anchor than whatever start-of-capture signal was available:
/// `correctedAnchor = stopHostTime - fileDurationSeconds`.
public enum AnchorCorrection {
    public struct Result: Equatable {
        /// `stopHostTime - fileDurationSeconds` — the anchor implied by the file's actual,
        /// measured duration and when the track stopped.
        public let correctedAnchor: Double
        /// `correctedAnchor - claimedAnchor`. Positive means the claimed (live) anchor was
        /// stamped too EARLY relative to the file's real first sample — the direction seen
        /// in every measured repro so far (a live start signal firing before capture is
        /// actually flowing, not after).
        public let deltaSeconds: Double

        public init(correctedAnchor: Double, deltaSeconds: Double) {
            self.correctedAnchor = correctedAnchor
            self.deltaSeconds = deltaSeconds
        }
    }

    /// - Parameters:
    ///   - claimedAnchor: the track's live `startedAtHostTime`, as originally stamped.
    ///   - stopHostTime: host-clock time at which the track (or the session) actually
    ///     stopped — same clock as `claimedAnchor`.
    ///   - fileDurationSeconds: the file's actual, probed duration (e.g. via
    ///     `AVAsset.load(.duration)`), NOT the manifest's `durationSeconds` (the session's
    ///     elapsed time), which is a different quantity entirely.
    public static func correct(claimedAnchor: Double, stopHostTime: Double,
                               fileDurationSeconds: Double,
                               inactiveDurationSeconds: Double = 0) -> Result {
        let corrected = stopHostTime - max(0, inactiveDurationSeconds) - fileDurationSeconds
        return Result(correctedAnchor: corrected, deltaSeconds: corrected - claimedAnchor)
    }
}
