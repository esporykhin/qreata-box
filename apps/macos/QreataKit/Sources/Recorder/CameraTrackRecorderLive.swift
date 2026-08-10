import Foundation
import AVFoundation
import QuartzCore

/// Records the default camera to an `.mp4` via `AVCaptureSession` + `AVCaptureMovieFileOutput`.
/// Thin IO wrapper — semantics only, exercised by the smoke CLI.
public final class CameraTrackRecorderLive: NSObject, TrackRecorder, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let output = AVCaptureMovieFileOutput()
    private let sessionQueue = DispatchQueue(label: "recorder.camera.session")
    /// `nil` keeps the existing behavior of picking AVFoundation's default camera.
    private let deviceID: String?

    private var startContinuation: CheckedContinuation<Void, Error>?
    private var stopContinuation: CheckedContinuation<Void, Error>?
    public private(set) var startedAtHostTime: Double?

    /// The live capture session, exposed so a caller (the camera preview bubble) can hang
    /// an `AVCaptureVideoPreviewLayer` off it. Only meaningfully non-nil once `start()` has
    /// configured and started `session`; nil-ish (running but no input) otherwise.
    public var captureSession: AVCaptureSession? { session.isRunning ? session : nil }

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
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                stopContinuation = continuation
                output.stopRecording()
            }
        } else {
            FileLog.log("CameraTrackRecorderLive.stop: output not recording, skipping stopRecording() wait")
        }
        await stopSessionRunning()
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
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            startContinuation = continuation
            output.startRecording(to: outputURL, recordingDelegate: self)
        }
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
        startContinuation = nil
        stopContinuation = nil
        startedAtHostTime = nil
        try? FileManager.default.removeItem(at: outputURL)
    }

    public func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL,
                            from connections: [AVCaptureConnection]) {
        guard let continuation = startContinuation else { return }
        startContinuation = nil
        startedAtHostTime = CACurrentMediaTime()
        continuation.resume()
    }

    public func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                            from connections: [AVCaptureConnection], error: Error?) {
        // If recording never actually started, AVFoundation only calls this delegate method
        // (with an error) — didStartRecordingTo never fires. Resume startContinuation first
        // so start() doesn't hang forever; stopContinuation is nil in that case anyway.
        if let continuation = startContinuation {
            startContinuation = nil
            let mapped = error.map { RecordingError.writerFailed($0.localizedDescription) }
                ?? RecordingError.writerFailed("recording did not start")
            continuation.resume(throwing: mapped)
            return
        }

        guard let continuation = stopContinuation else { return }
        stopContinuation = nil
        if let error, !isSuccessfulFinish(error) {
            continuation.resume(throwing: RecordingError.writerFailed(error.localizedDescription))
        } else {
            continuation.resume()
        }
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
