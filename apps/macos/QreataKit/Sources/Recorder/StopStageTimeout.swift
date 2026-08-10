import Foundation

/// Opts a non-`Sendable` reference (e.g. `AVAssetWriter`, or a `TrackRecorder` existential)
/// into crossing a `@Sendable` closure boundary explicitly, for the narrow case (like
/// `withStopStageTimeout`'s task group racing a call against a deadline) where nothing else
/// touches the value concurrently.
struct UncheckedSendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// Thrown by `withStopStageTimeout` when its ceiling elapses before `operation` finishes.
struct StopStageTimeoutError: Error {}

/// Races `operation` against a `seconds`-second timeout. If the timeout wins, cancels the
/// task group (best-effort — cancellation doesn't force a wedged ScreenCaptureKit/
/// AVFoundation/AVCaptureSession call to actually return, it just stops us waiting on it)
/// and throws `StopStageTimeoutError`, so a stuck `stop()` stage can never hang the whole
/// pipeline.
///
/// Shared across the module: `ScreenTrackRecorderLive.stop()` uses it per-stage
/// (stopCapture/finishWriting), and `RecordingSession.stop()` uses it to bound each track's
/// `stop()` call — the fix-wave repro that motivated the latter found a hang inside a
/// track's `stop()` (camera) with no timeout at all guarding it.
func withStopStageTimeout<T: Sendable>(
    seconds: Double, _ operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            throw StopStageTimeoutError()
        }
        defer { group.cancelAll() }
        guard let result = try await group.next() else {
            throw StopStageTimeoutError()
        }
        return result
    }
}
