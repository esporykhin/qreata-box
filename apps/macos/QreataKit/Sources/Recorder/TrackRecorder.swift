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
}

public extension TrackRecorder {
    func pause() async {}
    func resume() async {}
}
