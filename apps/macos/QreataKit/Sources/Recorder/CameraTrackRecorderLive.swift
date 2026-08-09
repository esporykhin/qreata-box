import Foundation
import AVFoundation

/// Records the default camera to an `.mp4` via `AVCaptureSession` + `AVCaptureMovieFileOutput`.
/// Thin IO wrapper — semantics only, exercised by the smoke CLI.
public final class CameraTrackRecorderLive: NSObject, TrackRecorder, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let output = AVCaptureMovieFileOutput()

    private var startContinuation: CheckedContinuation<Void, Error>?
    private var stopContinuation: CheckedContinuation<Void, Error>?

    public func start(outputURL: URL) async throws {
        // The session owns the target path; a stale file from a prior failed/aborted
        // attempt must not make startRecording(to:) fail.
        try? FileManager.default.removeItem(at: outputURL)

        do {
            try await authorizeIfNeeded()
            try configureSession()
            try await beginRecording(outputURL: outputURL)
        } catch {
            cleanUpAfterStartFailure(outputURL: outputURL)
            throw error as? RecordingError ?? RecordingError.deviceUnavailable("camera")
        }
    }

    public func stop() async throws {
        guard session.isRunning else { return }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            stopContinuation = continuation
            output.stopRecording()
        }
        session.stopRunning()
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
        guard let device = AVCaptureDevice.default(for: .video) else {
            throw RecordingError.deviceUnavailable("camera")
        }

        let input: AVCaptureDeviceInput
        do {
            input = try AVCaptureDeviceInput(device: device)
        } catch {
            throw RecordingError.deviceUnavailable("camera")
        }

        session.beginConfiguration()
        session.sessionPreset = .high

        guard session.canAddInput(input) else {
            session.commitConfiguration()
            throw RecordingError.deviceUnavailable("camera")
        }
        session.addInput(input)

        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            throw RecordingError.deviceUnavailable("camera")
        }
        session.addOutput(output)
        session.commitConfiguration()
    }

    private func beginRecording(outputURL: URL) async throws {
        session.startRunning()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            startContinuation = continuation
            output.startRecording(to: outputURL, recordingDelegate: self)
        }
    }

    /// Undoes the session/input/output state built up before the failure so a retry at the
    /// same `outputURL` starts from a clean slate.
    private func cleanUpAfterStartFailure(outputURL: URL) {
        if session.isRunning {
            session.stopRunning()
        }
        for input in session.inputs {
            session.removeInput(input)
        }
        if session.outputs.contains(where: { $0 === output }) {
            session.removeOutput(output)
        }
        startContinuation = nil
        stopContinuation = nil
        try? FileManager.default.removeItem(at: outputURL)
    }

    public func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL,
                            from connections: [AVCaptureConnection]) {
        startContinuation?.resume()
        startContinuation = nil
    }

    public func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                            from connections: [AVCaptureConnection], error: Error?) {
        if let error {
            stopContinuation?.resume(throwing: RecordingError.writerFailed(error.localizedDescription))
        } else {
            stopContinuation?.resume()
        }
        stopContinuation = nil
    }
}
