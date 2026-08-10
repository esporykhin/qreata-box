import Foundation
import ScreenCaptureKit
import AVFoundation
import QuartzCore
import os

/// Records the main display (video + system audio) to an `.mp4` via ScreenCaptureKit
/// and `AVAssetWriter`. Thin IO wrapper — semantics only, exercised by the smoke CLI.
public final class ScreenTrackRecorderLive: NSObject, TrackRecorder, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    /// Per-stage logging around `start`/`stop` so a hung recording can be pinpointed to a
    /// specific await (stopCapture vs finishWriting vs a specific track) from Console.app.
    static let logger = Logger(subsystem: "ru.qreata.studio", category: "recorder")

    /// Ceiling for the two blocking `stop()` awaits below — SCK's `stopCapture()` and
    /// `AVAssetWriter.finishWriting()` have both been observed to hang indefinitely in the
    /// field (see stop-fixwave repro). Either timing out must never prevent `stop()` from
    /// returning/throwing so the caller (and, up the chain, `RecordingSession.stop()`) can
    /// still finalize the other tracks and persist the project.
    private static let stopStageTimeout: Double = 5

    private let display: DisplayInfo
    private let configuration: RecordingConfiguration
    private let dimensions: Dimensions
    private let outputQueue = DispatchQueue(label: "recorder.screen.output")

    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var sessionStarted = false

    /// Resumed by the first complete video frame `start()` sees, so `start()` doesn't
    /// return until capture has actually begun producing frames (mirrors camera/mic, which
    /// already await their own started signal). `nil` once resumed/torn down. Written from
    /// both the caller's thread (`awaitFirstFrame`) and SCK's output-queue callback
    /// (`handleVideo`), so access goes through `stateLock` like `_startedAtHostTime`.
    private var _firstFrameContinuation: CheckedContinuation<Void, Error>?

    /// `startedAtHostTime` and `streamError` are written from SCK's delegate/output callback
    /// contexts (which fire on `outputQueue`/an SCK-owned thread) and read from `stop()` on
    /// the caller's thread; `stateLock` guards both so those two sides never race.
    private let stateLock = NSLock()
    private var _startedAtHostTime: Double?
    private var _streamError: Error?

    public var startedAtHostTime: Double? {
        stateLock.lock(); defer { stateLock.unlock() }
        return _startedAtHostTime
    }

    /// Set when SCK reports the stream stopped unexpectedly (display disconnect, permission
    /// revoked mid-recording, etc). `stop()` surfaces it so callers know the file may be
    /// partial even though `finishWriting` itself succeeded.
    public var streamError: Error? {
        stateLock.lock(); defer { stateLock.unlock() }
        return _streamError
    }

    public init(display: DisplayInfo, configuration: RecordingConfiguration, dimensions: Dimensions) {
        self.display = display
        self.configuration = configuration
        self.dimensions = dimensions
    }

    /// Grace period for `awaitFirstFrame()` — **not** a hard gate: SCK only delivers video
    /// frames when screen *content* changes, and this recorder excludes the cursor from
    /// capture, so a genuinely static screen can legitimately produce zero frames for many
    /// seconds. A live repro hit exactly this (a static screen at record start threw
    /// `deviceUnavailable` after a 10s hard timeout). So `awaitFirstFrame()` now only waits
    /// this long as a best-effort head start for `startedAtHostTime`/the writer session;
    /// timing out is not an error — see its doc comment.
    private static let firstFrameTimeout: Double = 1.5

    public func start(outputURL: URL) async throws {
        // The session owns the target path; a stale file from a prior failed/aborted
        // attempt must not make AVAssetWriter's construction fail.
        try? FileManager.default.removeItem(at: outputURL)

        do {
            try setUpWriter(outputURL: outputURL)
            try await setUpStream()
            try await awaitFirstFrame()
        } catch {
            cleanUpAfterStartFailure(outputURL: outputURL)
            throw error as? RecordingError ?? mapStartError(error)
        }
    }

    /// Best-effort: waits up to `firstFrameTimeout` for capture to produce a complete frame
    /// (so `startedAtHostTime` is already set by the time `start()` returns in the common
    /// case, mirroring camera/mic). On a static screen, SCK may legitimately not deliver a
    /// frame within that window — that is NOT a failure: capture is live regardless, and
    /// the writer session starts whenever the first sample actually arrives (in
    /// `handleVideo`), same as before this method existed. Only genuine stream death
    /// (`stream(_:didStopWithError:)` firing) is treated as a real failure, and resumes
    /// immediately rather than waiting out the timer.
    ///
    /// Consequence: `screenStartHostTime` can now land *after* `RecordingSession`'s
    /// `sessionStartHostTime` (measured right after every track's `start()` returns) — the
    /// old "screen starts no later than session start" invariant no longer holds on a
    /// static screen. `PlayerController` accounts for this (negative lead-in is legitimate
    /// there now).
    private func awaitFirstFrame() async throws {
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                stateLock.lock()
                _firstFrameContinuation = continuation
                stateLock.unlock()

                outputQueue.asyncAfter(deadline: .now() + Self.firstFrameTimeout) { [weak self] in
                    self?.resumeFirstFrameContinuation(with: .failure(FirstFrameGracePeriodElapsed()))
                }
            }
        } catch is FirstFrameGracePeriodElapsed {
            Self.logger.info(
                "screen start: no frame within \(Self.firstFrameTimeout, privacy: .public)s (static screen?) — proceeding")
            FileLog.log("ScreenTrackRecorderLive.awaitFirstFrame: первый кадр ещё не пришёл — экран статичен, продолжаем")
        }
        // Any other error (stream death via `stream(_:didStopWithError:)`) propagates as a
        // genuine start failure.
    }

    /// Resumes `_firstFrameContinuation` exactly once, whichever of "first complete frame
    /// arrived" (`handleVideo`) or "timeout fired" (`awaitFirstFrame`) gets there first;
    /// the loser's call becomes a no-op since the continuation is already cleared.
    private func resumeFirstFrameContinuation(with result: Result<Void, Error>) {
        stateLock.lock()
        let continuation = _firstFrameContinuation
        _firstFrameContinuation = nil
        stateLock.unlock()
        guard let continuation else { return }
        switch result {
        case .success:
            continuation.resume()
        case .failure(let error):
            continuation.resume(throwing: error)
        }
    }

    /// Builds the `AVAssetWriter` and its inputs and assigns them to `self` as soon as the
    /// writer exists, so any later throw in this method (or in `setUpStream`) is still
    /// covered by `cleanUpAfterStartFailure`, which removes the on-disk file the writer's
    /// constructor already created at `outputURL`.
    private func setUpWriter(outputURL: URL) throws {
        let writer = try makeWriter(outputURL: outputURL)
        self.writer = writer

        let videoInput = makeVideoInput()
        let audioInput = makeAudioInput()
        guard writer.canAdd(videoInput), writer.canAdd(audioInput) else {
            throw RecordingError.writerFailed("cannot add writer inputs")
        }
        writer.add(videoInput)
        writer.add(audioInput)
        self.videoInput = videoInput
        self.audioInput = audioInput

        guard writer.startWriting() else {
            throw RecordingError.writerFailed(writer.error?.localizedDescription ?? "startWriting failed")
        }
        sessionStarted = false
    }

    private func setUpStream() async throws {
        let scDisplay = try await resolveSCDisplay()
        let filter = SCContentFilter(display: scDisplay, excludingWindows: await resolveOwnWindows())
        let streamConfiguration = makeStreamConfiguration()
        let stream = SCStream(filter: filter, configuration: streamConfiguration, delegate: self)
        self.stream = stream

        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: outputQueue)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: outputQueue)
        try await stream.startCapture()
    }

    /// Excluding this app's own windows from the capture is a nice-to-have (keeps the menu
    /// bar popover / editor window / camera preview bubble out of frame); a failure
    /// resolving `SCShareableContent` here must not block starting the recording at all —
    /// log and fall back to capturing with no window exclusions.
    private func resolveOwnWindows() async -> [SCWindow] {
        do {
            return try await ownWindows()
        } catch {
            Self.logger.error(
                "screen start: ownWindows resolution failed, capturing without exclusions: \(String(describing: error), privacy: .public)")
            return []
        }
    }

    /// Undoes the writer/stream state built up before the failure so a retry at the same
    /// `outputURL` doesn't fail with a stale "file already exists" / already-writing error.
    private func cleanUpAfterStartFailure(outputURL: URL) {
        if writer?.status == .writing {
            writer?.cancelWriting()
        }
        stream = nil
        writer = nil
        videoInput = nil
        audioInput = nil
        sessionStarted = false
        stateLock.lock()
        _startedAtHostTime = nil
        _streamError = nil
        stateLock.unlock()
        // Defensive: normally already consumed by `handleVideo` or `awaitFirstFrame`'s own
        // timeout by the time a start failure lands here, but guard against any leak.
        resumeFirstFrameContinuation(with: .failure(RecordingError.deviceUnavailable("экран: старт не удался")))
        try? FileManager.default.removeItem(at: outputURL)
    }

    public func stop() async throws {
        Self.logger.info("screen stop: stopCapture begin")
        await stopCaptureWithTimeout()
        Self.logger.info("screen stop: stopCapture end")
        stream = nil

        Self.logger.info("screen stop: markAsFinished")
        videoInput?.markAsFinished()
        audioInput?.markAsFinished()

        guard let writer else { return }

        Self.logger.info("screen stop: finishWriting begin")
        // `AVAssetWriter` isn't `Sendable`; boxing it makes the capture-across-tasks intent
        // explicit (matches this class's own `@unchecked Sendable` — nothing else touches
        // `writer` concurrently while this task group races the timeout).
        let boxedWriter = UncheckedSendableBox(writer)
        do {
            try await withStopStageTimeout(seconds: Self.stopStageTimeout) {
                await boxedWriter.value.finishWriting()
            }
            Self.logger.info("screen stop: finishWriting end status=\(writer.status.rawValue, privacy: .public)")
        } catch {
            Self.logger.error(
                "screen stop: finishWriting timed out after \(Self.stopStageTimeout, privacy: .public)s — cancelling writer")
            writer.cancelWriting()
            throw RecordingError.writerFailed("screen finalize timeout")
        }

        if writer.status == .failed {
            throw RecordingError.writerFailed(writer.error?.localizedDescription ?? "finishWriting failed")
        }
        if let streamError {
            throw RecordingError.writerFailed("stream stopped: \(streamError.localizedDescription)")
        }
    }

    /// `stopCapture()` failing or hanging must not block finalizing the writer — on timeout
    /// (or any other error) this logs and proceeds anyway, so `stop()` can still finalize
    /// whatever frames already reached the writer instead of hanging forever.
    private func stopCaptureWithTimeout() async {
        guard let stream else { return }
        do {
            try await withStopStageTimeout(seconds: Self.stopStageTimeout) {
                try await stream.stopCapture()
            }
        } catch is StopStageTimeoutError {
            Self.logger.error(
                "screen stop: stopCapture timed out after \(Self.stopStageTimeout, privacy: .public)s — proceeding to finalize writer anyway")
        } catch {
            Self.logger.error("screen stop: stopCapture failed: \(String(describing: error), privacy: .public)")
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        stateLock.lock()
        _streamError = error
        stateLock.unlock()
        // Stream death while `awaitFirstFrame()` is still waiting must not wait out the
        // grace-period timer — resume immediately so `start()` fails right away instead of
        // up to `firstFrameTimeout` seconds later. No-op if nothing is waiting (continuation
        // already nil, e.g. a frame already arrived or the timer already fired).
        resumeFirstFrameContinuation(with: .failure(mapStartError(error)))
    }

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                        of type: SCStreamOutputType) {
        guard sampleBuffer.isValid else { return }
        switch type {
        case .screen:
            handleVideo(sampleBuffer)
        case .audio:
            handleAudio(sampleBuffer)
        case .microphone:
            break
        @unknown default:
            break
        }
    }

    private func handleVideo(_ sampleBuffer: CMSampleBuffer) {
        guard isCompleteVideoFrame(sampleBuffer) else { return }
        guard let videoInput, videoInput.isReadyForMoreMediaData else { return }
        if !sessionStarted {
            writer?.startSession(atSourceTime: sampleBuffer.presentationTimeStamp)
            sessionStarted = true
            let hostTime = CACurrentMediaTime()
            stateLock.lock()
            _startedAtHostTime = hostTime
            stateLock.unlock()
            resumeFirstFrameContinuation(with: .success(()))
        }
        videoInput.append(sampleBuffer)
    }

    private func handleAudio(_ sampleBuffer: CMSampleBuffer) {
        guard sessionStarted else { return }
        guard let audioInput, audioInput.isReadyForMoreMediaData else { return }
        audioInput.append(sampleBuffer)
    }

    /// Excludes this app's own windows (menu-bar popover, editor window, and — the live
    /// camera preview bubble — a floating `NSPanel` belonging to the same bundle) from the
    /// capture filter. Since the preview bubble is just another window owned by this
    /// bundle, this exclusion is what keeps it out of the recorded video with no
    /// bubble-specific logic needed here.
    private func ownWindows() async throws -> [SCWindow] {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.current
        } catch {
            throw mapStartError(error)
        }
        return Self.ownWindows(from: content.windows)
    }

    static func ownWindows(from windows: [SCWindow]) -> [SCWindow] {
        guard let bundleID = Bundle.main.bundleIdentifier else { return [] }
        return windows.filter { $0.owningApplication?.bundleIdentifier == bundleID }
    }

    /// `SCContentFilter` needs a live `SCDisplay`, not just an id, so the shareable-content
    /// snapshot is re-resolved here and matched against the id captured in `DisplayInfo`.
    private func resolveSCDisplay() async throws -> SCDisplay {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.current
        } catch {
            throw mapStartError(error)
        }
        guard let match = content.displays.first(where: { $0.displayID == display.displayID }) else {
            throw RecordingError.deviceUnavailable("экран: выбранный дисплей недоступен")
        }
        return match
    }
}

/// Opts a non-`Sendable` reference (e.g. `AVAssetWriter`) into crossing a `@Sendable`
/// closure boundary explicitly, for the narrow case (like `withStopStageTimeout`'s task
/// group racing a call against a deadline) where nothing else touches the value
/// concurrently.
private struct UncheckedSendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// Thrown by `withStopStageTimeout` when its ceiling elapses before `operation` finishes.
private struct StopStageTimeoutError: Error {}

/// Internal signal used by `awaitFirstFrame()` to distinguish "grace period elapsed, no
/// frame yet" (not an error — caught and swallowed there) from a genuine stream failure
/// (propagated as-is). Never crosses `awaitFirstFrame()`'s own `do`/`catch`.
private struct FirstFrameGracePeriodElapsed: Error {}

/// Races `operation` against a `seconds`-second timeout. If the timeout wins, cancels the
/// task group (best-effort — cancellation doesn't force a wedged ScreenCaptureKit/
/// AVFoundation call to actually return, it just stops us waiting on it) and throws
/// `StopStageTimeoutError`, so a stuck `stop()` stage can never hang the whole pipeline.
private func withStopStageTimeout<T: Sendable>(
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

private func makeWriter(outputURL: URL) throws -> AVAssetWriter {
    do {
        return try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
    } catch {
        throw RecordingError.writerFailed(error.localizedDescription)
    }
}

private func makeVideoSettings(dimensions: Dimensions, videoBitrate: Int) -> [String: Any] {
    [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: dimensions.width,
        AVVideoHeightKey: dimensions.height,
        AVVideoCompressionPropertiesKey: [
            AVVideoAverageBitRateKey: videoBitrate
        ]
    ]
}

private func makeAudioSettings(audioBitrate: Int) -> [String: Any] {
    [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: 48_000,
        AVNumberOfChannelsKey: 2,
        AVEncoderBitRateKey: audioBitrate
    ]
}

/// SCK attaches per-frame status to video sample buffers; structurally-valid buffers can
/// still carry `.blank`/`.suspended`/`.idle`/`.stopped` content around display sleep, lock,
/// or window/space transitions. Only `.complete` frames should reach the writer.
private func isCompleteVideoFrame(_ sampleBuffer: CMSampleBuffer) -> Bool {
    guard let attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
          let attachments = attachmentsArray.first,
          let statusRawValue = attachments[.status] as? Int,
          let status = SCFrameStatus(rawValue: statusRawValue) else {
        return false
    }
    return status == .complete
}

/// Delegates to `isScreenPermissionError` (`DisplayInfo.swift`) so the two independent
/// SCK-error call sites in this module stay in sync on what counts as a permission failure.
private func mapStartError(_ error: Error) -> RecordingError {
    guard isScreenPermissionError(error) else {
        return .deviceUnavailable("экран: \((error as NSError).localizedDescription)")
    }
    return .permissionDenied("screen")
}

private extension ScreenTrackRecorderLive {
    func makeVideoInput() -> AVAssetWriterInput {
        let input = AVAssetWriterInput(mediaType: .video,
                                        outputSettings: makeVideoSettings(dimensions: dimensions,
                                                                           videoBitrate: configuration.videoBitrate))
        input.expectsMediaDataInRealTime = true
        return input
    }

    func makeAudioInput() -> AVAssetWriterInput {
        let input = AVAssetWriterInput(mediaType: .audio,
                                        outputSettings: makeAudioSettings(audioBitrate: RecordingConfiguration.audioBitrate))
        input.expectsMediaDataInRealTime = true
        return input
    }

    func makeStreamConfiguration() -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = dimensions.width
        configuration.height = dimensions.height
        configuration.showsCursor = false
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: Int32(self.configuration.fps))
        configuration.capturesAudio = true
        return configuration
    }
}
