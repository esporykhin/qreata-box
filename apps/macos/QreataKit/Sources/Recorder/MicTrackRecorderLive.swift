import Foundation
import AVFoundation
import QuartzCore
import EditModel

/// Records the default microphone to an `.m4a` via `AVAudioRecorder`. Simplest working
/// option for a standalone audio track — no session graph needed. Thin IO wrapper —
/// semantics only, exercised by the smoke CLI.
///
/// Anchor correction (root cause of the audible desync bug): `AVAudioRecorder` has NO
/// first-sample callback — the live anchor stamped in `beginRecording` below can only ever
/// be "right after `record()` returned", which is BEFORE the audio hardware/encoder has
/// actually produced its first sample. A live repro (`20260812-145046.qreataproj`, a
/// clean/simultaneous stop across every track) measured this directly: mic.m4a was 0.45s
/// SHORTER than its live anchor implied — i.e. the live anchor was stamped ~0.45s too
/// early. That 0.45s IS the audible desync users hit. Since `stop()` genuinely happens at
/// (very close to) the same host-clock moment for every track on a clean stop, and the
/// finalized file's ACTUAL duration is knowable precisely by probing it, `stop()` below
/// recomputes the anchor as `stopHostTime - probedFileDuration` (`EditModel
/// .AnchorCorrection`) and OVERWRITES `startedAtHostTime` with that corrected value before
/// `RecordingSession.stop()` ever reads it — post-hoc, but honest, and it lands in the
/// manifest instead of the original guess.
public final class MicTrackRecorderLive: NSObject, TrackRecorder, @unchecked Sendable {
    private var recorder: AVAudioRecorder?
    /// `nil` keeps the existing behavior of picking the system's default microphone.
    /// `AVAudioRecorder` has no per-instance input-device API on macOS (unlike
    /// `AVCaptureSession`), so a non-nil id is accepted for API parity with
    /// `CameraTrackRecorderLive` but device routing still follows the system default.
    private let deviceID: String?
    /// The URL `beginRecording` started writing into — kept around so `stop()` can probe
    /// the finalized file's actual duration for the post-hoc anchor correction above.
    private var outputURL: URL?
    public private(set) var startedAtHostTime: Double?
    private var pauseStartedAtHostTime: Double?
    private var pausedDuration: Double = 0

    public init(deviceID: String? = nil) {
        self.deviceID = deviceID
    }

    public func start(outputURL: URL) async throws {
        // The session owns the target path; a stale file from a prior failed/aborted
        // attempt must not make AVAudioRecorder's construction fail.
        try? FileManager.default.removeItem(at: outputURL)

        do {
            try await authorizeIfNeeded()
            try beginRecording(outputURL: outputURL)
        } catch {
            cleanUpAfterStartFailure(outputURL: outputURL)
            throw error as? RecordingError ?? RecordingError.deviceUnavailable("микрофон: \(error)")
        }
    }

    /// `AVAudioRecorder.pause()`/`.record()` leave the file's existing samples untouched and
    /// resume appending where recording left off — no timestamp bookkeeping needed here,
    /// unlike `ScreenTrackRecorderLive`.
    public func pause() async {
        guard pauseStartedAtHostTime == nil, recorder != nil else { return }
        pauseStartedAtHostTime = CACurrentMediaTime()
        recorder?.pause()
    }

    public func resume() async {
        guard let pauseStartedAtHostTime else { return }
        pausedDuration += CACurrentMediaTime() - pauseStartedAtHostTime
        self.pauseStartedAtHostTime = nil
        _ = recorder?.record()
    }

    public func stop() async throws {
        guard let recorder else { return }
        let claimedAnchor = startedAtHostTime
        let finishedOutputURL = outputURL
        recorder.stop()
        self.recorder = nil
        // Captured immediately after `stop()` returns — `AVAudioRecorder.stop()` closes the
        // file synchronously, so this is as close to the file's actual finalize moment as
        // this process gets, and matches the "stop is simultaneous across tracks" assumption
        // the correction below relies on.
        let stopHostTime = CACurrentMediaTime()
        let totalPausedDuration = pausedDuration
            + (pauseStartedAtHostTime.map { max(0, stopHostTime - $0) } ?? 0)
        pauseStartedAtHostTime = nil
        pausedDuration = 0
        guard let claimedAnchor, let finishedOutputURL else { return }
        guard let fileDuration = await MediaDurationProbe.duration(at: finishedOutputURL) else {
            FileLog.log("MicTrackRecorderLive.stop: could not probe mic.m4a duration, keeping live anchor uncorrected")
            return
        }
        let correction = AnchorCorrection.correct(claimedAnchor: claimedAnchor, stopHostTime: stopHostTime,
                                                   fileDurationSeconds: fileDuration,
                                                   inactiveDurationSeconds: totalPausedDuration)
        FileLog.log(String(format: """
            MicTrackRecorderLive.stop: post-hoc anchor correction — claimed=%.6f corrected=%.6f \
            delta=%+.3fs (stopHostTime=%.6f fileDuration=%.3fs)
            """, claimedAnchor, correction.correctedAnchor, correction.deltaSeconds,
            stopHostTime, fileDuration))
        startedAtHostTime = correction.correctedAnchor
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
        pauseStartedAtHostTime = nil
        pausedDuration = 0
        self.outputURL = outputURL
        self.recorder = recorder
    }

    /// Undoes the recorder state built up before the failure so a retry at the same
    /// `outputURL` doesn't fail with a stale "file already exists" error.
    private func cleanUpAfterStartFailure(outputURL: URL) {
        recorder?.stop()
        recorder = nil
        startedAtHostTime = nil
        self.outputURL = nil
        pauseStartedAtHostTime = nil
        pausedDuration = 0
        try? FileManager.default.removeItem(at: outputURL)
    }
}
