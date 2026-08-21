import EditModel
import Foundation

/// Converts `mic.m4a` file-time timestamps (what the speech engine reports) into
/// **session time** (what `EditState`'s segments/playhead and `Transcript` use). Same
/// lead-in formula as `RenderEngine.TrackLeadIns`/`QreataApp.PlayerController`'s
/// canonical timebase doc comment — duplicated here in pure form rather than depending
/// on `RenderEngine` (Transcription only depends on `EditModel`, per its seam).
public enum MicTimebase {
    /// Value stamped on `Transcript.timebase` once its segments/words have been shifted
    /// from mic-file time to session time — see that property's doc comment.
    public static let sessionMarker = "session"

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

    /// Shifts every segment's/word's timing in `transcript` from mic-file time to
    /// session time by `leadIn` (`MicLeadInRecovery.leadIn(manifest:)` at the call
    /// site — recovers a corrupted stored anchor the plain `micLeadIn(manifest:)`
    /// formula above would get wrong; see that type's doc comment), and stamps
    /// `timebase = sessionMarker` on the result so a later load knows it's already
    /// shifted and won't shift it again. A no-op re-stamp when `transcript` already
    /// carries the marker — callers that only want a single shift should still guard
    /// with `alreadyShifted` before calling this, so the shift only ever runs once per
    /// transcript's lifetime (a double shift would double-subtract `leadIn`).
    public static func shiftedToSessionTime(_ transcript: Transcript, leadIn: Double) -> Transcript {
        let segments = transcript.segments.map { segment -> TranscriptSegment in
            let words = segment.words?.map { word in
                TranscriptWord(start: sessionTime(fileTime: word.start, micLeadIn: leadIn),
                                end: sessionTime(fileTime: word.end, micLeadIn: leadIn),
                                text: word.text)
            }
            return TranscriptSegment(start: sessionTime(fileTime: segment.start, micLeadIn: leadIn),
                                     end: sessionTime(fileTime: segment.end, micLeadIn: leadIn),
                                     text: segment.text, words: words)
        }
        return Transcript(locale: transcript.locale, segments: segments, createdAt: transcript.createdAt,
                          timebase: sessionMarker)
    }

    /// Whether `transcript`'s times are already session time (the shift above has
    /// already run and stamped the marker) — the guard `TranscriptionViewModel.start()`
    /// uses to decide whether a freshly-loaded transcript needs the one-time
    /// shift-and-resave migration.
    public static func alreadyShifted(_ transcript: Transcript) -> Bool {
        transcript.timebase == sessionMarker
    }
}
