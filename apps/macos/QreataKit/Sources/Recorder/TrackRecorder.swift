import EditModel
import Foundation

public enum RecordingError: Error, Equatable {
    case permissionDenied(String)
    case deviceUnavailable(String)
    case writerFailed(String)
}

/// Contract shared by live recorders (screen/camera/mic) and the session orchestrator.
/// `start` returns once the track is actually writing; `stop` finalizes the file.
public protocol TrackRecorder: AnyObject {
    func start(outputURL: URL) async throws
    func stop() async throws

    /// Suspends capture without finalizing the file — the counterpart to `resume()`.
    /// Default (no-op) implementation below keeps existing conformers and fakes compiling.
    func pause() async

    /// Resumes capture after `pause()` — the track is responsible for keeping its output
    /// gap-free (e.g. shifting timestamps by the paused duration).
    func resume() async

    /// Host-clock time (same clock as `RecordingSession`'s default clock) at which this
    /// track actually began capturing media — `nil` until that has happened. Lets the
    /// future `RenderEngine` align tracks that started writing at different real moments.
    var startedAtHostTime: Double? { get }

    /// Non-fatal degradation this track recovered from (or is still carrying) as of the
    /// last `stop()` — e.g. `ScreenTrackRecorderLive` reports the SCK stream having died
    /// mid-recording even when the file `stop()` produced is still perfectly usable.
    /// `nil` (the default) means a clean run. `RecordingSession.stop()` reads this — not
    /// `stop()`'s thrown/not-thrown outcome alone — to tell "usable but incomplete" apart
    /// from "no usable file at all" (see `RecordingOutcomeAggregator`).
    var recordingWarning: String? { get }

    /// Continuation segments this track restarted into after a non-fatal mid-recording
    /// failure. Empty for tracks that never needed one (the default, and the only value
    /// camera/mic ever report — only `ScreenTrackRecorderLive` currently restarts).
    var screenContinuations: [ScreenContinuation] { get }
}

public extension TrackRecorder {
    func pause() async {}
    func resume() async {}
    var recordingWarning: String? { nil }
    var screenContinuations: [ScreenContinuation] { [] }
}
