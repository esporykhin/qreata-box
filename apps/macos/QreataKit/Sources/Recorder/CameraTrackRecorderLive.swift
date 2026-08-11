import Foundation
import AVFoundation
import QuartzCore

/// Records the default camera to an `.mp4` via `AVCaptureSession` + `AVCaptureMovieFileOutput`.
/// Thin IO wrapper — semantics only, exercised by the smoke CLI.
public final class CameraTrackRecorderLive: NSObject, TrackRecorder, AVCaptureFileOutputRecordingDelegate,
                                             AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let output = AVCaptureMovieFileOutput()
    /// Live BGRA frames for the camera-bubble preview compositor (Task 8) — a second,
    /// non-file output on the SAME session as `output`, added in the same `configureSession`
    /// pass (see that method's doc comment for why it must not be added later). Recording
    /// itself always goes through `output`/`AVCaptureMovieFileOutput` untouched — this
    /// output never writes to disk, it only feeds `previewFrameHandler`.
    private let videoDataOutput = AVCaptureVideoDataOutput()
    private let videoDataOutputQueue = DispatchQueue(label: "recorder.camera.videoData")
    private let sessionQueue = DispatchQueue(label: "recorder.camera.session")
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
        /// Set right before `output.stopRecording()` is called — lets `fileOutput(_:
        /// didFinishRecordingTo:...)` tell "we asked for this" apart from an unprompted
        /// early finalize (see `unexpectedFinishError`).
        var stopWasRequested = false
        /// Set when `didFinishRecordingTo` fires without either continuation set (i.e. the
        /// movie output finalized on its own, unprompted) AND that finalize is NOT
        /// AVFoundation's documented benign case (`isSuccessfulFinish` — an error with
        /// `AVErrorRecordingSuccessfullyFinishedKey == true`, e.g. a graph reconfiguration
        /// that still produced a complete file). Originally added after a live repro of a
        /// genuine truncation bug (attaching the preview to an already-recording session cut
        /// `camera.mp4` to ~0.3s — fixed at the source, see `attachPreviewIfNeeded`); a
        /// *second* repro then showed this same unprompted-finalize path firing benignly
        /// (full 16.5MB file, `-11806 "Recording Stopped"` with the success key true) and
        /// being misclassified as a failure — hence routing through `isSuccessfulFinish`
        /// before ever setting this. `stop()` surfaces a non-nil value here as `writerFailed`.
        var unexpectedFinishError: Error?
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
    /// an `AVCaptureVideoPreviewLayer` off it. Only meaningfully non-nil once `start()` has
    /// configured and started `session`; nil-ish (running but no input) otherwise.
    public var captureSession: AVCaptureSession? { session.isRunning ? session : nil }

    /// Called with the running `session` once it's started but BEFORE movie recording
    /// begins — see `attachPreviewIfNeeded`'s doc comment for why the ordering matters.
    /// Must be set before `start()` is called (`SessionHandleLive` sets it right after
    /// constructing this recorder). Invoked on the main actor.
    public var previewAttachment: ((AVCaptureSession) -> Void)?

    /// Fed live BGRA frames from `videoDataOutput`'s delegate callback, on
    /// `videoDataOutputQueue` — NOT the main actor/thread. Set by `SessionHandleLive`
    /// before `start()` (mirrors `previewAttachment`), wired through to
    /// `CameraPreviewWindowController`'s frame sink for the effect compositor.
    public var previewFrameHandler: ((CVPixelBuffer) -> Void)?

    public init(deviceID: String? = nil) {
        self.deviceID = deviceID
    }

    public func start(outputURL: URL) async throws {
        // The session owns the target path; a stale file from a prior failed/aborted
        // attempt must not make startRecording(to:) fail.
        try? FileManager.default.removeItem(at: outputURL)

        do {
            try await authorizeIfNeeded()
            try configureSession()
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
        guard output.isRecording else { return }
        output.pauseRecording()
    }

    public func resume() async {
        guard output.isRecording else { return }
        output.resumeRecording()
    }

    public func stop() async throws {
        FileLog.log("CameraTrackRecorderLive.stop: begin isRunning=\(session.isRunning) isRecording=\(output.isRecording)")
        guard session.isRunning else {
            FileLog.log("CameraTrackRecorderLive.stop: session not running, no-op")
            return
        }
        // `didFinishRecordingTo` — the delegate callback `stopContinuation` waits on — only
        // fires in response to an in-progress recording actually stopping. If `output` isn't
        // recording (e.g. it already finished/errored out on its own, or the live preview
        // layer sharing this session left it in a state where `startRecording` never took),
        // calling `stopRecording()` and waiting for that callback can hang forever — a live
        // repro found exactly this: `RecordingSession.stop()` wedged with no further log
        // lines once it reached the camera track. Skip the continuation entirely in that
        // case; there is nothing to wait for.
        if output.isRecording {
            withLockedState { $0.stopWasRequested = true }
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                withLockedState { $0.stopContinuation = continuation }
                output.stopRecording()
            }
        } else {
            FileLog.log("CameraTrackRecorderLive.stop: output not recording, skipping stopRecording() wait")
        }
        await stopSessionRunning()
        if let unexpectedFinishError = withLockedState({ $0.unexpectedFinishError }) {
            FileLog.log("CameraTrackRecorderLive.stop: surfacing earlier unexpected finalize as failure: \(String(describing: unexpectedFinishError))")
            throw RecordingError.writerFailed("камера: запись завершилась раньше времени — \(unexpectedFinishError.localizedDescription)")
        }
        FileLog.log("CameraTrackRecorderLive.stop: end OK")
    }

    private func authorizeIfNeeded() async throws {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            guard granted else { throw RecordingError.permissionDenied("camera") }
        case .denied, .restricted:
            throw RecordingError.permissionDenied("camera")
        @unknown default:
            throw RecordingError.permissionDenied("camera")
        }
    }

    private func configureSession() throws {
        guard let device = resolveDevice() else {
            throw RecordingError.deviceUnavailable("камера: устройство не найдено")
        }

        let input: AVCaptureDeviceInput
        do {
            input = try AVCaptureDeviceInput(device: device)
        } catch {
            throw RecordingError.deviceUnavailable("камера: не удалось открыть устройство — \(error.localizedDescription)")
        }

        session.beginConfiguration()
        session.sessionPreset = .high

        guard session.canAddInput(input) else {
            session.commitConfiguration()
            throw RecordingError.deviceUnavailable("камера: не удалось добавить вход в сессию")
        }
        session.addInput(input)

        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            throw RecordingError.deviceUnavailable("камера: не удалось добавить выход в сессию")
        }
        session.addOutput(output)

        // Same configuration pass as `output` above — deliberately NOT added later via a
        // separate `beginConfiguration`/`commitConfiguration` round, for the same reason
        // `previewAttachment` must run before `output.startRecording` (see
        // `attachPreviewIfNeeded`'s doc comment): reconfiguring an already-recording
        // session's graph can silently finalize the movie output early.
        videoDataOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        videoDataOutput.alwaysDiscardsLateVideoFrames = true
        videoDataOutput.setSampleBufferDelegate(self, queue: videoDataOutputQueue)
        guard session.canAddOutput(videoDataOutput) else {
            session.commitConfiguration()
            throw RecordingError.deviceUnavailable("камера: не удалось добавить видео-отвод превью в сессию")
        }
        session.addOutput(videoDataOutput)

        session.commitConfiguration()
    }

    /// Resolves the requested `deviceID` to a live `AVCaptureDevice`, falling back to
    /// AVFoundation's default camera when no id was requested.
    private func resolveDevice() -> AVCaptureDevice? {
        guard let deviceID else { return AVCaptureDevice.default(for: .video) }
        return AVCaptureDevice(uniqueID: deviceID)
    }

    private func beginRecording(outputURL: URL) async throws {
        await startSessionRunning()
        await attachPreviewIfNeeded()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            withLockedState { $0.startContinuation = continuation }
            FileLog.log("CameraTrackRecorderLive.beginRecording: output.startRecording called")
            output.startRecording(to: outputURL, recordingDelegate: self)
        }
    }

    /// Attaches the live camera preview (if `previewAttachment` is set) to `session`
    /// **before** `output.startRecording` is ever called, then gives the capture graph a
    /// brief moment to settle.
    ///
    /// Confirmed root cause of a live bug: `AVCaptureVideoPreviewLayer(session:)`
    /// attaching to a session that's ALREADY recording reconfigures the capture graph —
    /// this was silently finalizing `camera.mp4` at ~0.3s every time (screen/mic recorded
    /// full length; only camera was cut short), because the preview bubble is shown right
    /// after recording starts. An earlier fix (the `output.isRecording` guard in `stop()`)
    /// only masked the symptom (a hang waiting on a delegate callback for an
    /// already-finished item) without addressing why the item finished after 0.3s in the
    /// first place. Attaching the preview here, before `output.startRecording`, means any
    /// graph reconfiguration it triggers happens before there's a recording in progress to
    /// disrupt.
    private func attachPreviewIfNeeded() async {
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

    /// `AVCaptureSession.startRunning()`/`stopRunning()` are synchronous and can block for
    /// tens of milliseconds while the capture graph spins up/down; running them on
    /// `sessionQueue` keeps that off the calling (cooperative-pool) thread, mirroring how
    /// `ScreenTrackRecorderLive` isolates its own IO work.
    private func startSessionRunning() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async { [self] in
                session.startRunning()
                continuation.resume()
            }
        }
    }

    private func stopSessionRunning() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async { [self] in
                session.stopRunning()
                continuation.resume()
            }
        }
    }

    /// Undoes the session/input/output state built up before the failure so a retry at the
    /// same `outputURL` starts from a clean slate.
    private func cleanUpAfterStartFailure(outputURL: URL) async {
        if session.isRunning {
            await stopSessionRunning()
        }
        for input in session.inputs {
            session.removeInput(input)
        }
        if session.outputs.contains(where: { $0 === output }) {
            session.removeOutput(output)
        }
        if session.outputs.contains(where: { $0 === videoDataOutput }) {
            session.removeOutput(videoDataOutput)
        }
        withLockedState { $0 = MutableState() }
        try? FileManager.default.removeItem(at: outputURL)
    }

    public func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL,
                            from connections: [AVCaptureConnection]) {
        let continuation = withLockedState { state -> CheckedContinuation<Void, Error>? in
            let taken = state.startContinuation
            state.startContinuation = nil
            if taken != nil {
                state.startedAtHostTime = CACurrentMediaTime()
            }
            return taken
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
        // without `stop()` ever being called. This alone is not proof anything went
        // wrong — a live repro showed this firing with a full-length, fully-written
        // `camera.mp4` (16.5MB) and `error` set to `AVFoundationErrorDomain -11806`
        // ("Recording Stopped") with `AVErrorRecordingSuccessfullyFinishedKey == true` in
        // its `userInfo`: AVFoundation's documented benign case (see
        // `isSuccessfulFinish`'s doc comment) — a graph reconfiguration event (e.g. the
        // preview bubble's panel being hidden) can legitimately finalize a *complete*
        // file this way. Route through the SAME `isSuccessfulFinish` check the
        // `stopContinuation` branch above already uses, so "benign, file is complete" and
        // "actually truncated/failed" are classified identically regardless of which
        // branch handles them. Only a finalize that ISN'T the documented benign case
        // remains a stored error.
        if !stopWasRequested {
            if let error, !isSuccessfulFinish(error) {
                FileLog.log("CameraTrackRecorderLive.fileOutput: camera recording ended unexpectedly: \(String(describing: error))")
                withLockedState { $0.unexpectedFinishError = error }
            } else if error == nil {
                FileLog.log("CameraTrackRecorderLive.fileOutput: camera recording ended unexpectedly with no error — treating as failure")
                withLockedState { $0.unexpectedFinishError = RecordingError.writerFailed("recording ended unexpectedly") }
            } else {
                FileLog.log("CameraTrackRecorderLive.fileOutput: finalize benign (successfully finished), файл полный")
            }
        }
    }

    /// `AVCaptureVideoDataOutputSampleBufferDelegate` callback — fires on
    /// `videoDataOutputQueue` for every live frame `videoDataOutput` delivers, independent
    /// of `output`'s file recording. `alwaysDiscardsLateVideoFrames = true` means a slow
    /// consumer here just misses frames rather than backing up the capture pipeline.
    public func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                               from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        previewFrameHandler?(pixelBuffer)
    }

    /// `didFinishRecordingTo` can report a non-nil `error` even when the file is complete
    /// and usable — e.g. `AVErrorMaximumDurationReached` or other benign stop reasons. Per
    /// AVFoundation's documented contract, `AVErrorRecordingSuccessfullyFinishedKey` in the
    /// error's `userInfo` tells us which case it is.
    private func isSuccessfulFinish(_ error: Error) -> Bool {
        let nsError = error as NSError
        return (nsError.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) ?? false
    }
}
