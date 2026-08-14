import Foundation

/// Recovers manifests where a screen-stream restart overwrote the primary file's anchor
/// with the continuation anchor. The primary file duration and continuation session start
/// meet at the same boundary, so their difference is the original file's pre-session head.
public enum ScreenLeadInRecovery {
    public static func leadIn(manifest: ProjectManifest, primaryDuration: Double? = nil) -> Double {
        guard let sessionStart = manifest.sessionStartHostTime,
              let screenStart = manifest.screenStartHostTime else { return 0 }
        let stored = sessionStart - screenStart
        guard stored < -1,
              let primaryDuration, primaryDuration.isFinite,
              let continuation = manifest.screenContinuations?.first else { return stored }
        let continuationSessionStart = continuation.startHostTime - sessionStart
        return max(0, primaryDuration - continuationSessionStart)
    }
}
