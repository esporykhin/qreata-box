import Foundation
import AVFoundation
import QuartzCore

/// Records the default microphone to an `.m4a` via `AVAudioRecorder`. Simplest working
/// option for a standalone audio track — no session graph needed. Thin IO wrapper —
/// semantics only, exercised by the smoke CLI.
public final class MicTrackRecorderLive: NSObject, TrackRecorder, @unchecked Sendable {
    private var recorder: AVAudioRecorder?
    public private(set) var startedAtHostTime: Double?

    public func start(outputURL: URL) async throws {
        // The session owns the target path; a stale file from a prior failed/aborted
        // attempt must not make AVAudioRecorder's construction fail.
        try? FileManager.default.removeItem(at: outputURL)

        do {
            try await authorizeIfNeeded()
            try beginRecording(outputURL: outputURL)
        } catch {
            cleanUpAfterStartFailure(outputURL: outputURL)
            throw error as? RecordingError ?? RecordingError.deviceUnavailable("mic")
        }
    }

    public func stop() async throws {
        recorder?.stop()
        recorder = nil
    }

    private func authorizeIfNeeded() async throws {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            guard granted else { throw RecordingError.permissionDenied("mic") }
        case .denied, .restricted:
            throw RecordingError.permissionDenied("mic")
        @unknown default:
            throw RecordingError.permissionDenied("mic")
        }
    }

    private func beginRecording(outputURL: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: RecordingConfiguration.audioBitrate
        ]

        let recorder: AVAudioRecorder
        do {
            recorder = try AVAudioRecorder(url: outputURL, settings: settings)
        } catch {
            throw RecordingError.writerFailed(error.localizedDescription)
        }

        guard recorder.record() else {
            throw RecordingError.writerFailed("mic")
        }
        startedAtHostTime = CACurrentMediaTime()
        self.recorder = recorder
    }

    /// Undoes the recorder state built up before the failure so a retry at the same
    /// `outputURL` doesn't fail with a stale "file already exists" error.
    private func cleanUpAfterStartFailure(outputURL: URL) {
        recorder?.stop()
        recorder = nil
        startedAtHostTime = nil
        try? FileManager.default.removeItem(at: outputURL)
    }
}
