import EditModel
import Foundation

/// Converts `mic.m4a` file-time timestamps (what the speech engine reports) into
/// **session time** (what `EditState`'s segments/playhead and `Transcript` use). Same
/// lead-in formula as `RenderEngine.TrackLeadIns`/`QreataApp.PlayerController`'s
/// canonical timebase doc comment — duplicated here in pure form rather than depending
/// on `RenderEngine` (Transcription only depends on `EditModel`, per its seam).
public enum MicTimebase {
    /// `leadIn = sessionStartHostTime - micStartHostTime`; `0` whenever the manifest
    /// lacks either anchor (older projects, or projects recorded without a mic).
    public static func micLeadIn(manifest: ProjectManifest) -> Double {
        guard let sessionStart = manifest.sessionStartHostTime,
              let micStart = manifest.micStartHostTime else { return 0 }
        return sessionStart - micStart
    }

    /// `sessionTime = fileTime - micLeadIn`, the inverse of `RenderPlan`'s
    /// `fileTime = sessionTime + leadIn`.
    public static func sessionTime(fileTime: Double, micLeadIn: Double) -> Double {
        fileTime - micLeadIn
    }
}
