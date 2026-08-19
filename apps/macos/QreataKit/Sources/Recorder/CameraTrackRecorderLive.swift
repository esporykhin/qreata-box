import Foundation
import AVFoundation
import QuartzCore
import EditModel

/// Records the default camera to an `.mp4` via `CameraSessionHubLive`'s shared
/// `AVCaptureSession` + a per-recording `AVCaptureMovieFileOutput`. Thin IO wrapper —
/// semantics only, exercised by the smoke CLI.
///
/// Warm-start (perf fix): this used to own and fully configure its OWN `AVCaptureSession`
/// from scratch on every `start()` — full device negotiation, paid a second time right
/// after the launcher's `SelfPreviewController` had just paid it once and been torn down.
/// A live repro measured ~13s lost to exactly this double negotiation. Session/device
/// ownership now lives in `CameraSessionHubLive` (shared with `SelfPreviewController`);
/// this type just asks the hub for the already-running session (a near-instant no-op when
/// the launcher panel pre-warmed it) and attaches a movie output to it.
public final class CameraTrackRecorderLive: NSObject, TrackRecorder, AVCaptureFileOutputRecordingDelegate,
                                             @unchecked Sendable {
    // `CameraSessionHubLive.shared` is `@MainActor`-isolated; every access below goes
    // through `await` (or is itself already inside a `MainActor.run`/`@MainActor` context)
    // rather than being cached in a stored property, which a nonisolated `init` couldn't
    // legally read.
    private var movieOutput: AVCaptureMovieFileOutput?
    /// `nil` keeps the existing behavior of picking AVFoundation's default camera.
    private let deviceID: String?

    /// All state written from both the calling task (`start`/`stop`) and AVFoundation's
    /// delegate callbacks (`fileOutput(_:didStartRecordingTo:...)`/`didFinishRecordingTo:`,
    /// which fire on an AVFoundation-owned thread, not necessarily the caller's) lives here,
    /// behind `stateLock` — mirrors `ScreenTrackRecorderLive`'s `stateLock`/`_startedAtHostTime`
    /// pattern. Continuations are always taken-and-niled under the lock, then `.resume()`d
    /// *outside* it (resuming a continuation can synchronously run arbitrary caller code, which
    /// must never happen while `stateLock` is held).
    private struct MutableState {
        var startContinuation: CheckedContinuation<Void, Error>?
        var stopContinuation: CheckedContinuation<Void, Error>?
        var startedAtHostTime: Double?
        /// Set right before `output.startRecording(to:recordingDelegate:)` is called —
        /// lets `fileOutput(_:didStartRecordingTo:...)` log how long AVFoundation itself
        /// took to actually begin writing, isolating that sub-step from everything before
        /// it (hub session reuse, movie-output attach, preview-settle sleep).
        var startRecordingCalledAt: Double?
        /// Set right before `output.stopRecording()` is called — lets `fileOutput(_:
        /// didFinishRecordingTo:...)` tell "we asked for this" apart from an unprompted
        /// early finalize (see `unexpectedFinishError`).
        var stopWasRequested = false
        /// Set when `didFinishRecordingTo` fires without either continuation set (i.e. the
        /// movie output finalized on its own, unprompted) AND that finalize is NOT
        /// AVFoundation's documented benign case (`isSuccessfulFinish` — an error with
        /// `AVErrorRecordingSuccessfullyFinishedKey == true`, e.g. a graph reconfiguration
        /// that still produced a complete file). `stop()` surfaces a non-nil value here as
        /// `writerFailed`.
        var unexpectedFinishError: Error?
        /// The URL `start()` was originally asked to record into — kept around (not just
        /// consumed once) so an unexpected mid-recording finalize (`didFinishRecordingTo`
        /// firing with `stopWasRequested == false`) can attempt to restart recording into a
        /// CONTINUATION file rather than just losing everything after that point.
        var originalOutputURL: URL?
        /// How many continuation files have been started so far after an anomaly — feeds
        /// `RecordingContinuation.continuationURL(for:attempt:)` so repeated anomalies don't
        /// collide on the same filename.
        var continuationAttempt = 0
    }

    private let stateLock = NSLock()
    private var state = MutableState()

    /// Runs `body` with exclusive access to `state`, returning its result. `body` must not
    /// call back into any method that itself takes `stateLock` (no re-entrant locking) or
    /// resume a continuation (see `MutableState`'s doc comment on why continuations are
    /// resumed outside the lock).
    private func withLockedState<T>(_ body: (inout MutableState) -> T) -> T {
        stateLock.lock()
        defer { stateLock.unlock() }
        return body(&state)
    }

    public private(set) var startedAtHostTime: Double? {
        get { withLockedState { $0.startedAtHostTime } }
        set { withLockedState { $0.startedAtHostTime = newValue } }
    }

    /// The live capture session, exposed so a caller (the camera preview bubble) can hang
    /// an `AVCaptureVideoPreviewLayer` off it — now just a passthrough to the shared hub's
    /// session.
    @MainActor
    public var captureSession: AVCaptureSession? { CameraSessionHubLive.shared.captureSession }

    /// Called with the running session once it's started but BEFORE movie recording
    /// begins — see `attachPreviewIfNeeded`'s doc comment for why the ordering matters.
    /// Must be set before `start()` is called (`SessionHandleLive` sets it right after
    /// constructing this recorder). Invoked on the main actor.
    public var previewAttachment: ((AVCaptureSession) -> Void)?

    /// Fed live BGRA frames from the hub's shared video-data output — NOT the main
    /// actor/thread. Set by `SessionHandleLive` before `start()` (mirrors
    /// `previewAttachment`), wired through to `CameraPreviewWindowController`'s frame sink
    /// for the effect compositor.
    public var previewFrameHandler: ((CVPixelBuffer) -> Void)?

    public init(deviceID: String? = nil) {
        self.deviceID = deviceID
    }

    public func start(outputURL: URL) async throws {
        // The session owns the target path; a stale file from a prior failed/aborted
        // attempt must not make startRecording(to:) fail.
        try? FileManager.default.removeItem(at: outputURL)

        do {
            let sessionReadyAt = CACurrentMediaTime()
            guard let session = await CameraSessionHubLive.shared.ensureRunning(deviceID: deviceID) else {
                throw RecordingError.deviceUnavailable("камера: не удалось открыть устройство")
            }
            FileLog.log(String(format: "CameraTrackRecorderLive.start: hub session ready after %.0fms",
                                (CACurrentMediaTime() - sessionReadyAt) * 1000))
            await attachPreviewIfNeeded(session: session)
            try await beginRecording(outputURL: outputURL)
        } catch {
            await cleanUpAfterStartFailure(outputURL: outputURL)
            throw error as? RecordingError ?? RecordingError.deviceUnavailable("камера: \(error)")
        }
    }

    /// `AVCaptureMovieFileOutput` already buffers no output while paused and resumes
    /// writing at the same point it left off — no PTS bookkeeping needed here, unlike
    /// `ScreenTrackRecorderLive`. Guarded by `isRecording` since pausing/resuming when
    /// nothing is recording is a documented no-op risk on some AVFoundation versions.
    public func pause() async {
        guard let movieOutput, movieOutput.isRecording else { return }
        movieOutput.pauseRecording()
    }

    public func resume() async {
        guard let movieOutput, movieOutput.isRecording else { return }
        movieOutput.resumeRecording()
    }

    public func stop() async throws {
        let isRecordingNow = movieOutput?.isRecording ?? false
        FileLog.log("CameraTrackRecorderLive.stop: begin isRecording=\(isRecordingNow)")
        guard let movieOutput else {
            FileLog.log("CameraTrackRecorderLive.stop: no movie output; releasing hub")
            await releaseCameraSession()
            return
        }
        // `didFinishRecordingTo` — the delegate callback `stopContinuation` waits on — only
        // fires in response to an in-progress recording actually stopping. If `output` isn't
        // recording (e.g. it already finished/errored out on its own, or the live preview
        // layer sharing this session left it in a state where `startRecording` never took),
        // calling `stopRecording()` and waiting for that callback can hang forever — a live
        // repro found exactly this. Skip the continuation entirely in that case; there is
        // nothing to wait for.
        do {
            if movieOutput.isRecording {
                withLockedState { $0.stopWasRequested = true }
                try await withTaskCancellationHandler(operation: {
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                        withLockedState { $0.stopContinuation = continuation }
                        movieOutput.stopRecording()
                    }
                }, onCancel: { [weak self] in
                    // `withStopStageTimeout` cancels its operation task when the delegate
                    // callback wedges. Cancellation cannot force AVFoundation to return,
                    // so release the physical device independently of that continuation.
                    Task { await self?.releaseCameraSession() }
                })
            } else {
                FileLog.log("CameraTrackRecorderLive.stop: output not recording, skipping stopRecording() wait")
            }
        } catch {
            await releaseCameraSession()
            self.movieOutput = nil
            throw error
        }
        // Safety net (see `logAnchorCrossCheck`'s doc comment): captured right after the
        // movie output actually stopped, BEFORE any further await lets more wall-clock time
        // pass, so `stopHostTime` here is as close as possible to the file's real finalize
        // moment — same reasoning `MicTrackRecorderLive.stop()` uses.
        let stopHostTime = CACurrentMediaTime()
        let originalOutputURL = withLockedState { $0.originalOutputURL }
        await releaseCameraSession()
        self.movieOutput = nil
        if let originalOutputURL {
            await logAnchorCrossCheck(outputURL: originalOutputURL, stopHostTime: stopHostTime)
        }
        if let unexpectedFinishError = withLockedState({ $0.unexpectedFinishError }) {
            FileLog.log("CameraTrackRecorderLive.stop: surfacing earlier unexpected finalize as failure: \(String(describing: unexpectedFinishError))")
            throw RecordingError.writerFailed("камера: запись завершилась раньше времени — \(unexpectedFinishError.localizedDescription)")
        }
        FileLog.log("CameraTrackRecorderLive.stop: end OK")
    }

    private func beginRecording(outputURL: URL) async throws {
        let attachStart = CACurrentMediaTime()
        guard let output = await CameraSessionHubLive.shared.attachMovieOutput() else {
            throw RecordingError.deviceUnavailable("камера: не удалось добавить выход записи в сессию")
        }
        FileLog.log(String(format: "CameraTrackRecorderLive.beginRecording: movie output attached after %.0fms",
                            (CACurrentMediaTime() - attachStart) * 1000))
        movieOutput = output
        // Live frames for the recording bubble's effect compositor route through the
        // hub's single frame slot from this point on — replacing whatever
        // `SelfPreviewController` had wired for the idle-panel preview.
        await MainActor.run {
            CameraSessionHubLive.shared.frameHandler = { [weak self] pixelBuffer in
                self?.previewFrameHandler?(pixelBuffer)
            }
        }
        let startCallAt = CACurrentMediaTime()
        // Structural immutability guard (Bug: background-toggle-kills-recording): lock the
        // shared hub's session graph exactly here, right before AVFoundation actually begins
        // writing — `CameraSessionHubLive.reconfigure`/`stop` refuse any further graph
        // mutation until `unlockGraphForRecording()` in `stop()`/`cleanUpAfterStartFailure`
        // below. See `CaptureGraphLock`'s doc comment for the confirmed root cause this
        // closes off.
        await MainActor.run { CameraSessionHubLive.shared.lockGraphForRecording() }
        withLockedState { $0.originalOutputURL = outputURL }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            withLockedState {
                $0.startContinuation = continuation
                $0.startRecordingCalledAt = startCallAt
            }
            FileLog.log("CameraTrackRecorderLive.beginRecording: output.startRecording called")
            output.startRecording(to: outputURL, recordingDelegate: self)
        }
    }

    /// Attaches the live camera preview (if `previewAttachment` is set) to `session`
    /// **before** movie recording is ever started, then gives the capture graph a brief
    /// moment to settle.
    ///
    /// Confirmed root cause of a live bug: `AVCaptureVideoPreviewLayer(session:)`
    /// attaching to a session that's ALREADY recording reconfigures the capture graph —
    /// this was silently finalizing `camera.mp4` at ~0.3s every time. Attaching the
    /// preview here, before recording starts, means any graph reconfiguration it triggers
    /// happens before there's a recording in progress to disrupt. Still true with the
    /// shared hub session: the session may already be running (warm-started for the
    /// launcher's idle preview), but it is NOT yet recording at this point.
    private func attachPreviewIfNeeded(session: AVCaptureSession) async {
        guard let previewAttachment else { return }
        FileLog.log("CameraTrackRecorderLive.attachPreviewIfNeeded: begin")
        await MainActor.run {
            previewAttachment(session)
        }
        // Let the session graph settle after the preview layer's connection is added,
        // before starting the movie output.
        try? await Task.sleep(nanoseconds: 100_000_000)
        FileLog.log("CameraTrackRecorderLive.attachPreviewIfNeeded: end")
    }

    /// Undoes the movie-output state built up before the failure so a retry at the same
    /// `outputURL` starts from a clean slate. Recording has already taken ownership from
    /// any opt-in preview, so this must also release the physical camera.
    private func cleanUpAfterStartFailure(outputURL: URL) async {
        await releaseCameraSession()
        movieOutput = nil
        withLockedState { $0 = MutableState() }
        try? FileManager.default.removeItem(at: outputURL)
    }

    /// Releases every recording-owned camera resource. The graph must be unlocked before
    /// `CameraSessionHubLive.stop()` so its structural recording guard can never leave the
    /// privacy indicator on after stop, cancel, or a failed start.
    private func releaseCameraSession() async {
        await CameraSessionHubLive.shared.detachMovieOutput()
        await MainActor.run {
            CameraSessionHubLive.shared.frameHandler = nil
            CameraSessionHubLive.shared.unlockGraphForRecording()
        }
        await CameraSessionHubLive.shared.stop()
    }

    public func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL,
                            from connections: [AVCaptureConnection]) {
        let now = CACurrentMediaTime()
        let (continuation, calledAt) = withLockedState { state -> (CheckedContinuation<Void, Error>?, Double?) in
            let taken = state.startContinuation
            state.startContinuation = nil
            let calledAt = state.startRecordingCalledAt
            if taken != nil {
                state.startedAtHostTime = now
            }
            return (taken, calledAt)
        }
        if let calledAt {
            FileLog.log(String(format: "CameraTrackRecorderLive.fileOutput.didStartRecordingTo: fired %.0fms after startRecording() call",
                                (now - calledAt) * 1000))
        }
        continuation?.resume()
    }

    public func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                            from connections: [AVCaptureConnection], error: Error?) {
        // Unconditional — even (especially) when neither continuation below is waiting —
        // so a silent early finalize (the confirmed root cause of the "camera.mp4 is
        // always ~0.3s" bug) can never hide again. Includes the file's byte size, which is
        // a much clearer "something is wrong" signal than duration for a movie fragment
        // that may not even have a fully-written moov atom yet.
        let stopWasRequested = withLockedState { $0.stopWasRequested }
        let byteSize = (try? FileManager.default.attributesOfItem(atPath: outputFileURL.path)[.size] as? Int) ?? nil
        FileLog.log("""
            CameraTrackRecorderLive.fileOutput.didFinishRecordingTo: url=\(outputFileURL.lastPathComponent) \
            bytes=\(byteSize.map(String.init) ?? "nil") error=\(String(describing: error)) \
            stopWasRequested=\(stopWasRequested)
            """)

        // If recording never actually started, AVFoundation only calls this delegate method
        // (with an error) — didStartRecordingTo never fires. Resume startContinuation first
        // so start() doesn't hang forever; stopContinuation is nil in that case anyway.
        let startContinuation = withLockedState { state -> CheckedContinuation<Void, Error>? in
            let taken = state.startContinuation
            state.startContinuation = nil
            return taken
        }
        if let startContinuation {
            let mapped = error.map { RecordingError.writerFailed($0.localizedDescription) }
                ?? RecordingError.writerFailed("recording did not start")
            startContinuation.resume(throwing: mapped)
            return
        }

        let stopContinuation = withLockedState { state -> CheckedContinuation<Void, Error>? in
            let taken = state.stopContinuation
            state.stopContinuation = nil
            return taken
        }
        if let stopContinuation {
            if let error, !isSuccessfulFinish(error) {
                stopContinuation.resume(throwing: RecordingError.writerFailed(error.localizedDescription))
            } else {
                stopContinuation.resume()
            }
            return
        }

        // Neither continuation was set: the movie output finalized entirely on its own,
        // without `stop()` ever being called. Confirmed root cause of the
        // background-toggle-kills-recording bug: a live repro showed THIS firing right after
        // `performCycleBackground`, `stopWasRequested=false`, with
        // `AVErrorRecordingSuccessfullyFinishedKey == true` (AVFoundation's documented
        // "benign" case) — the file itself was complete, but the RECORDING the user asked
        // for was NOT: it lost everything from that point on. An unrequested finalize is
        // ALWAYS an anomaly worth surfacing loudly, even when AVFoundation calls it
        // "successful" — this no longer swallows that case as silent success. Every branch
        // below also tries to keep the take alive by restarting into a continuation file.
        if !stopWasRequested {
            if let error, !isSuccessfulFinish(error) {
                FileLog.log("CameraTrackRecorderLive.fileOutput: ANOMALY — camera recording ended unexpectedly: \(String(describing: error))")
                withLockedState { $0.unexpectedFinishError = error }
            } else if error == nil {
                FileLog.log("CameraTrackRecorderLive.fileOutput: ANOMALY — camera recording ended unexpectedly with no error — treating as failure")
                withLockedState { $0.unexpectedFinishError = RecordingError.writerFailed("recording ended unexpectedly") }
            } else {
                FileLog.log("""
                    CameraTrackRecorderLive.fileOutput: ANOMALY — recording finalized itself \
                    without stop() being called (AVFoundation reports this file as complete, \
                    but the take was cut short); attempting a continuation recording
                    """)
            }
            attemptAnomalyRestart(after: error)
        }
    }

    /// Best-effort self-heal for an unrequested mid-recording finalize (see
    /// `fileOutput(_:didFinishRecordingTo:...)`'s doc comment): if the shared hub session is
    /// still running, ask it for its (still-attached, reusable) movie output and start a
    /// FRESH `startRecording(to:)` into a continuation file, so the take keeps capturing
    /// rather than silently ending. This does not (and cannot) recover the gap between the
    /// unexpected finalize and this restart, and does not stitch the continuation file back
    /// together with the original — that stitching is left to the editor/export pipeline,
    /// which already has to reason about multiple clips. If the hub isn't running, or
    /// re-attaching fails, this just logs loudly and gives up — `stop()` still surfaces
    /// `unexpectedFinishError` (when set) as a thrown error either way.
    private func attemptAnomalyRestart(after error: Error?) {
        if let error, isDiskFull(error) {
            FileLog.log("CameraTrackRecorderLive.attemptAnomalyRestart: disk full, not retrying")
            return
        }
        guard let originalOutputURL = withLockedState({ $0.originalOutputURL }) else {
            FileLog.log("CameraTrackRecorderLive.attemptAnomalyRestart: no original output URL recorded, cannot continue")
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard CameraSessionHubLive.shared.isRunning else {
                FileLog.log("CameraTrackRecorderLive.attemptAnomalyRestart: hub session no longer running, giving up")
                return
            }
            guard let output = await CameraSessionHubLive.shared.attachMovieOutput() else {
                FileLog.log("CameraTrackRecorderLive.attemptAnomalyRestart: no movie output available, giving up")
                return
            }
            guard !output.isRecording else {
                // Already recording again (e.g. a legitimate `stop()`/restart raced this) —
                // nothing to do.
                return
            }
            let decision = self.withLockedState { state -> CameraRestartDecision in
                let decision = CameraRestartPolicy.decide(attemptsSoFar: state.continuationAttempt)
                if case .attempt = decision {
                    state.continuationAttempt += 1
                }
                return decision
            }
            let attempt: Int
            switch decision {
            case .attempt(let number):
                attempt = number
            case .giveUp:
                FileLog.log("CameraTrackRecorderLive.attemptAnomalyRestart: restart budget spent, giving up")
                return
            }
            let continuationURL = RecordingContinuation.continuationURL(for: originalOutputURL, attempt: attempt)
            try? FileManager.default.removeItem(at: continuationURL)
            self.movieOutput = output
            FileLog.log("CameraTrackRecorderLive.attemptAnomalyRestart: restarting into \(continuationURL.lastPathComponent)")
            output.startRecording(to: continuationURL, recordingDelegate: self)
        }
    }

    /// Safety net for the camera's live anchor (stamped in `fileOutput(_:didStartRecordingTo:
    /// from:)` above from `didStartRecordingTo` — AVFoundation's documented "first data
    /// written" signal, the best PER-FRAME signal this recorder has). Even that signal can
    /// still land measurably before the actual first sample landed in the file — a live
    /// repro (`20260812-145046.qreataproj`, a clean/simultaneous stop) measured camera.mp4
    /// 4.29s SHORTER than its live anchor implied. Deliberately does NOT overwrite
    /// `startedAtHostTime` (unlike `MicTrackRecorderLive.stop()`'s mandatory correction —
    /// see its doc comment for why the mic case is different): a mid-recording anomaly
    /// restart (`attemptAnomalyRestart`) can leave `originalOutputURL`'s file shorter than
    /// the live anchor for entirely legitimate reasons unrelated to anchor accuracy, so
    /// blindly trusting `stopHostTime - fileDuration` here could make a CORRECT anchor
    /// worse. This only LOGS the discrepancy loudly, so a bad camera anchor can always be
    /// spotted from `qreata.log` (or `RecordingSession.stop()`'s own automatic sync-check —
    /// see its doc comment) instead of only surfacing as a silent freeze/drift in the editor.
    private func logAnchorCrossCheck(outputURL: URL, stopHostTime: Double) async {
        guard let claimedAnchor = startedAtHostTime else { return }
        guard let fileDuration = await MediaDurationProbe.duration(at: outputURL) else {
            FileLog.log("CameraTrackRecorderLive.stop: could not probe camera.mp4 duration for anchor cross-check")
            return
        }
        let correction = AnchorCorrection.correct(claimedAnchor: claimedAnchor, stopHostTime: stopHostTime,
                                                   fileDurationSeconds: fileDuration)
        FileLog.log(String(format: """
            CameraTrackRecorderLive.stop: anchor cross-check — live=%.6f post-hoc estimate=%.6f \
            delta=%+.3fs (stopHostTime=%.6f fileDuration=%.3fs)%@
            """, claimedAnchor, correction.correctedAnchor, correction.deltaSeconds,
            stopHostTime, fileDuration, abs(correction.deltaSeconds) > 0.05 ? " — MISMATCH, camera anchor may be inaccurate" : ""))
    }

    /// `didFinishRecordingTo` can report a non-nil `error` even when the file is complete
    /// and usable — e.g. `AVErrorMaximumDurationReached` or other benign stop reasons. Per
    /// AVFoundation's documented contract, `AVErrorRecordingSuccessfullyFinishedKey` in the
    /// error's `userInfo` tells us which case it is.
    private func isSuccessfulFinish(_ error: Error) -> Bool {
        let nsError = error as NSError
        return (nsError.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) ?? false
    }

    private func isDiskFull(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == AVFoundationErrorDomain && nsError.code == AVError.diskFull.rawValue
    }
}

enum CameraRestartDecision: Equatable {
    case attempt(number: Int)
    case giveUp
}

enum CameraRestartPolicy {
    static let maximumAttempts = 1

    static func decide(attemptsSoFar: Int) -> CameraRestartDecision {
        guard attemptsSoFar < maximumAttempts else { return .giveUp }
        return .attempt(number: attemptsSoFar + 1)
    }
}

/// Pure filename math for `CameraTrackRecorderLive.attemptAnomalyRestart` — no I/O, no
/// AVFoundation, so it's unit-testable on its own. `camera.mp4` + attempt 1 →
/// `camera-continued-1.mp4`, attempt 2 → `camera-continued-2.mp4`, etc., so repeated
/// anomalies in the same take never collide on the same filename.
enum RecordingContinuation {
    static func continuationURL(for baseURL: URL, attempt: Int) -> URL {
        let ext = baseURL.pathExtension
        let base = baseURL.deletingPathExtension().lastPathComponent
        let dir = baseURL.deletingLastPathComponent()
        let name = ext.isEmpty ? "\(base)-continued-\(attempt)" : "\(base)-continued-\(attempt).\(ext)"
        return dir.appendingPathComponent(name)
    }
}
