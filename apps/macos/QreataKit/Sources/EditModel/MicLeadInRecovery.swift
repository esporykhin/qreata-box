import Foundation

/// Repairs mic anchors written by the old pause-unaware post-hoc correction. In Qreata
/// the mic starts before session zero, so a large negative lead-in is impossible. When
/// the file duration is available, its excess over active session duration recovers the
/// pre-session audio head accurately; before the probe completes, zero is the safe fallback.
public enum MicLeadInRecovery {
    public static let invalidNegativeTolerance: Double = 1

    public static func leadIn(manifest: ProjectManifest, fileDuration: Double? = nil) -> Double {
        guard let sessionStart = manifest.sessionStartHostTime,
              let micStart = manifest.micStartHostTime else { return 0 }
        let stored = sessionStart - micStart
        guard stored < -invalidNegativeTolerance else { return stored }
        guard let fileDuration, fileDuration.isFinite else { return 0 }
        return max(0, fileDuration - manifest.durationSeconds)
    }
}
