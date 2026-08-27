import EditModel
import Foundation

public enum RecordingError: Error, Equatable {
    case permissionDenied(String)
    case deviceUnavailable(String)
    case writerFailed(String)
    /// Stable source-selection failure. Kept structured until the app boundary so UI
    /// localization never depends on a diagnostic string from the recorder module.
    case captureTarget(CaptureTargetError)
    /// Recording was refused before any writer was opened because the destination volume
    /// cannot satisfy the capture reserve policy.  The app localizes this estimate.
    case diskSpace(CaptureDiskEstimate)
}

/// Thread-safe, low-volume observations sent by live recorders to the session health
/// owner.  This stays at the recorder boundary: sample queues must never know about UI
/// timers or file-system probing.
public enum CaptureHealthEvent: Sendable {
    /// Proves that the capture source is delivering data without inflating the writer's
    /// delivered-sample/byte counters. Useful for preview paths that observe the source
    /// independently of an encoder queue.
    case heartbeat(CaptureTrack)
    case sample(CaptureTrack, bytes: Int64)
    case dropped(CaptureTrack, count: Int64)
    case failed(CaptureTrack, message: String)
    case connected(CaptureTrack, Bool)
    case audioLevel(CaptureTrack, Double?)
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

    /// Installs a durable-media callback before `start()`.  A live recorder calls it once
    /// when a chunk becomes the current open writer and again after that writer is sealed
    /// (or fails).  The session owns the callback's serialization and atomic persistence;
    /// recorder implementations must never assume it runs on their media queue.
    ///
    /// Keeping this at the track boundary makes rolling recovery additive: camera and mic
    /// can remain monolithic until they gain the same guarantee, and test fakes keep the
    /// no-op default below.
    func setChunkReporter(_ reporter: @escaping @Sendable (TrackChunk) -> Void)

    /// Installs the optional live-health sink.  It receives source samples, writer
    /// failures and connection changes from recorder-owned queues.
    func setHealthReporter(_ reporter: @escaping @Sendable (CaptureHealthEvent) -> Void)
}

public extension TrackRecorder {
    func pause() async {}
    func resume() async {}
    var recordingWarning: String? { nil }
    var screenContinuations: [ScreenContinuation] { [] }
    func setChunkReporter(_ reporter: @escaping @Sendable (TrackChunk) -> Void) {}
    func setHealthReporter(_ reporter: @escaping @Sendable (CaptureHealthEvent) -> Void) {}
}
