import EditModel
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

    /// Pause state, also guarded by `stateLock` — `handleVideo`/`handleAudio` read it on
    /// the SCK output-queue thread; `pause()`/`resume()` are called from the caller's task.
    private var _paused = false
    /// Host time (`CACurrentMediaTime()`) at which the current pause began; `nil` when not
    /// paused. Used to measure the pause's length once `resume()` closes it.
    private var _pauseBeganHost: Double?
    /// Cumulative amount subtracted from every sample's PTS before it's appended, so the
    /// written file has no gap where paused time would otherwise sit. Grows by each closed
    /// pause's measured length.
    private var _ptsOffset: CMTime = .zero

    public var startedAtHostTime: Double? {
        stateLock.lock(); defer { stateLock.unlock() }
        return _startedAtHostTime
    }

    /// Set when SCK reports the stream stopped unexpectedly (display disconnect, permission
    /// revoked mid-recording, etc). Cleared again if a mid-recording automatic restart (see
    /// `stream(_:didStopWithError:)`) succeeds — at that point capture is healthy again and
    /// there is nothing left to warn about. `recordingWarning` (below) is what `stop()`/
    /// `RecordingSession` actually read; this stays `internal` for tests.
    var streamError: Error? {
        stateLock.lock(); defer { stateLock.unlock() }
        return _streamError
    }

    /// The original `outputURL` `start()` was called with — kept around so a mid-recording
    /// restart (`handleStreamDeathMidRecording`) knows where to derive the continuation
    /// file's path from.
    private var originalOutputURL: URL?

    /// Set once `handleStreamDeathMidRecording()` has made its one allowed restart attempt
    /// (success or failure) — a second stream death never tries again, matching the "ONE
    /// automatic restart" contract.
    private var _hasAttemptedRestart = false

    /// Continuation segments started after a mid-recording restart — see `ScreenContinuation`'s
    /// doc comment. Read by `RecordingSession.stop()` to seed the manifest.
    private var _continuations: [ScreenContinuation] = []

    public var recordingWarning: String? {
        streamError.map { "stream stopped: \($0.localizedDescription)" }
    }

    public var screenContinuations: [ScreenContinuation] {
        stateLock.lock(); defer { stateLock.unlock() }
        return _continuations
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
        originalOutputURL = outputURL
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
        let filter = SCContentFilter(display: scDisplay,
                                      excludingApplications: await resolveOwnApplication(),
                                      exceptingWindows: [])
        let streamConfiguration = makeStreamConfiguration()
        let stream = SCStream(filter: filter, configuration: streamConfiguration, delegate: self)
        self.stream = stream

        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: outputQueue)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: outputQueue)
        try await stream.startCapture()
    }

    /// Excludes this whole app (not a per-window snapshot) from the capture — keeps the
    /// menu bar popover, editor window, and the live camera preview bubble out of frame.
    /// A per-window `excludingWindows:` list taken once at stream setup went stale the
    /// moment a window was created *after* recording started (a live repro caught exactly
    /// this: the camera preview panel is created only once recording begins, so it wasn't
    /// in that snapshot and got burned into `screen.mp4`). Excluding the whole application
    /// instead means any window this app creates — now or later — is excluded, regardless
    /// of when it appears. A failure resolving `SCShareableContent`, or not finding this
    /// app's bundle ID among the shareable applications (e.g. an unsigned dev build with no
    /// bundle identifier), must not block starting the recording at all — log and fall back
    /// to capturing with no exclusions.
    private func resolveOwnApplication() async -> [SCRunningApplication] {
        guard let bundleID = Bundle.main.bundleIdentifier else {
            Self.logger.error("screen start: Bundle.main.bundleIdentifier is nil — capturing without self-exclusion")
            FileLog.log("ScreenTrackRecorderLive.resolveOwnApplication: no bundle identifier, capturing without self-exclusion")
            return []
        }
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.current
        } catch {
            Self.logger.error(
                "screen start: resolving own application failed, capturing without exclusions: \(String(describing: error), privacy: .public)")
            FileLog.log("ScreenTrackRecorderLive.resolveOwnApplication: SCShareableContent failed: \(String(describing: error))")
            return []
        }
        let ownApps = content.applications.filter { $0.bundleIdentifier == bundleID }
        if ownApps.isEmpty {
            Self.logger.error("screen start: own application (bundleID=\(bundleID, privacy: .public)) not found among shareable applications")
            FileLog.log("ScreenTrackRecorderLive.resolveOwnApplication: bundleID=\(bundleID) not found among shareable applications")
        }
        return ownApps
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
        _paused = false
        _pauseBeganHost = nil
        _ptsOffset = .zero
        stateLock.unlock()
        // Defensive: normally already consumed by `handleVideo` or `awaitFirstFrame`'s own
        // timeout by the time a start failure lands here, but guard against any leak.
        resumeFirstFrameContinuation(with: .failure(RecordingError.deviceUnavailable("экран: старт не удался")))
        try? FileManager.default.removeItem(at: outputURL)
    }

    /// Marks capture as paused (checked before touching the clock, so a redundant call is
    /// free) — `handleVideo`/`handleAudio` start dropping samples on their very next call.
    /// Locking is done in the synchronous `markPaused()` rather than inline here: taking an
    /// `NSLock` directly inside an `async` function is unsupported under Swift 6 concurrency
    /// checking (each suspension point risks resuming on a different thread mid-hold).
    public func pause() async {
        markPaused()
    }

    /// Closes the pause and folds its measured length into `ptsOffset`, so the next sample's
    /// (unshifted) PTS lands right after the last one appended before the pause began. See
    /// `pause()`'s doc comment for why the lock is taken in a synchronous helper.
    public func resume() async {
        markResumed()
    }

    private func markPaused() {
        stateLock.lock(); defer { stateLock.unlock() }
        guard !_paused else { return }
        _paused = true
        _pauseBeganHost = CACurrentMediaTime()
    }

    private func markResumed() {
        stateLock.lock(); defer { stateLock.unlock() }
        guard _paused, let began = _pauseBeganHost else { return }
        let pauseSeconds = CACurrentMediaTime() - began
        _ptsOffset = CMTimeAdd(_ptsOffset, CMTime(seconds: pauseSeconds, preferredTimescale: 600))
        _paused = false
        _pauseBeganHost = nil
    }

    /// Synchronous, like `markPaused()`/`markResumed()` above — `stop()` (an `async` func)
    /// calls this rather than taking `stateLock` inline, for the same Swift 6 reason.
    private func resetPauseState() {
        stateLock.lock(); defer { stateLock.unlock() }
        _paused = false
        _pauseBeganHost = nil
        _ptsOffset = .zero
    }

    private var isPaused: Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return _paused
    }

    private var ptsOffset: CMTime {
        stateLock.lock(); defer { stateLock.unlock() }
        return _ptsOffset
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

        // Defensive: this instance isn't reused across recordings, but leaving stale pause
        // state behind after finalize invites exactly the kind of "worked in the repro I
        // tested, silently wrong the next time" bug this whole feature is about.
        resetPauseState()

        if writer.status == .failed {
            throw RecordingError.writerFailed(writer.error?.localizedDescription ?? "finishWriting failed")
        }
        // Deliberately NOT thrown: a non-nil `streamError` here means SCK's stream died
        // mid-recording, but `finishWriting` above still succeeded — the file on disk is a
        // valid, usable (if shorter-than-requested) recording. Throwing here used to collapse
        // that into an indistinguishable-from-"no usable file at all" failure up the chain
        // (the real incident this fixes: a 15-minute recording where only the screen track
        // died at ~380s, camera/mic ran the full 15.6 minutes, and the whole recording was
        // reported as lost). `recordingWarning` carries this forward as a non-fatal signal
        // instead — `RecordingSession.stop()` reads it to produce a partial-success verdict.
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
        Self.logger.fault("screen: SCStream died \(self.sessionStarted ? "mid-recording" : "during start"): \(String(describing: error), privacy: .public)")
        FileLog.log("ScreenTrackRecorderLive.didStopWithError: SCStream died \(sessionStarted ? "mid-recording" : "during start"): \(String(describing: error))")
        // Stream death while `awaitFirstFrame()` is still waiting must not wait out the
        // grace-period timer — resume immediately so `start()` fails right away instead of
        // up to `firstFrameTimeout` seconds later. No-op if nothing is waiting (continuation
        // already nil, e.g. a frame already arrived or the timer already fired).
        resumeFirstFrameContinuation(with: .failure(mapStartError(error)))

        // Only a death AFTER the writer session actually started is worth restarting —
        // a death during `start()` itself is already handled as a start failure above (this
        // instance is about to be torn down by `cleanUpAfterStartFailure`, not `stop()`).
        guard sessionStarted else { return }
        Task { [weak self] in
            await self?.handleStreamDeathMidRecording()
        }
    }

    /// The real incident this closes: SCK's delegate fired `didStopWithError` at ~380s into
    /// a 15.6-minute recording and NOTHING reacted until `stop()` ran minutes later — the
    /// screen writer was still technically "open" the whole time, so `finishWriting` at stop
    /// happened to still produce a valid (if truncated) file, but only by luck. Reacting here,
    /// immediately, means: (1) the current segment is finalized cleanly right at the death
    /// point instead of however `stop()` eventually finds it, and (2) ONE automatic restart is
    /// attempted into a continuation file, so a transient stream death (the reported cause in
    /// the incident log was macOS itself stopping the transmission) doesn't have to cost the
    /// rest of the recording at all.
    private func handleStreamDeathMidRecording() async {
        let alreadyAttempted = markRestartAttempted()
        guard ScreenRestartPolicy.decide(hasAttemptedRestart: alreadyAttempted) == .attempt else {
            FileLog.log("ScreenTrackRecorderLive.handleStreamDeathMidRecording: a restart was already attempted once this recording — giving up, screen stays partial from this death point")
            return
        }
        guard let originalOutputURL else {
            FileLog.log("ScreenTrackRecorderLive.handleStreamDeathMidRecording: no original output URL recorded, cannot restart")
            return
        }

        await finalizeCurrentWriterAfterDeath()

        let continuationURL = RecordingContinuation.continuationURL(for: originalOutputURL, attempt: 1)
        Self.logger.error("screen: attempting one automatic restart into \(continuationURL.lastPathComponent, privacy: .public)")
        FileLog.log("ScreenTrackRecorderLive.handleStreamDeathMidRecording: attempting restart into \(continuationURL.lastPathComponent)")
        do {
            try await restartCapture(outputURL: continuationURL)
            FileLog.log("ScreenTrackRecorderLive.handleStreamDeathMidRecording: restart succeeded, screen capture resumed into \(continuationURL.lastPathComponent)")
        } catch {
            FileLog.log("ScreenTrackRecorderLive.handleStreamDeathMidRecording: restart failed: \(String(describing: error)) — continuing recording with camera/mic only, screen stays partial")
            Self.logger.error("screen: automatic restart failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Cleanly finalizes whatever the (now-dead) stream's writer already has, exactly like
    /// `stop()`'s own finalize step but without a `stopCapture()` call (the stream is already
    /// gone — SCK does not want `stopCapture()` called on an already-stopped stream) — so the
    /// segment ending at the death point is a valid, playable file rather than left open. Nils
    /// out `stream`/`writer`/`videoInput`/`audioInput` unconditionally afterward: if the
    /// restart below fails, `stop()` must see a `nil` writer and simply no-op for this segment
    /// (it's already finalized here) rather than trying to finalize it a second time.
    private func finalizeCurrentWriterAfterDeath() async {
        videoInput?.markAsFinished()
        audioInput?.markAsFinished()
        if let writer, writer.status == .writing {
            let boxedWriter = UncheckedSendableBox(writer)
            do {
                try await withStopStageTimeout(seconds: Self.stopStageTimeout) {
                    await boxedWriter.value.finishWriting()
                }
                Self.logger.info("screen: finalized segment after stream death, status=\(writer.status.rawValue, privacy: .public)")
            } catch {
                Self.logger.error("screen: finalizing segment after stream death timed out — cancelling writer")
                writer.cancelWriting()
            }
        }
        stream = nil
        writer = nil
        videoInput = nil
        audioInput = nil
    }

    /// Builds a fresh writer + stream targeting `outputURL` and starts capturing into it.
    /// Live state (`writer`/`videoInput`/`audioInput`/`stream`) is only swapped in once
    /// `startCapture()` has actually succeeded — a failure here must leave nothing behind for
    /// `stop()` to trip over (the previous segment was already finalized by
    /// `finalizeCurrentWriterAfterDeath()` before this is called). On success, records a
    /// `ScreenContinuation` with a fresh host-time anchor and clears `_streamError` — capture
    /// is healthy again, so `stop()`/`recordingWarning` should stop reporting the earlier death.
    private func restartCapture(outputURL: URL) async throws {
        try? FileManager.default.removeItem(at: outputURL)
        let newWriter = try makeWriter(outputURL: outputURL)
        let newVideoInput = makeVideoInput()
        let newAudioInput = makeAudioInput()
        guard newWriter.canAdd(newVideoInput), newWriter.canAdd(newAudioInput) else {
            throw RecordingError.writerFailed("cannot add writer inputs (continuation)")
        }
        newWriter.add(newVideoInput)
        newWriter.add(newAudioInput)
        guard newWriter.startWriting() else {
            throw RecordingError.writerFailed(newWriter.error?.localizedDescription ?? "startWriting failed (continuation)")
        }

        let scDisplay = try await resolveSCDisplay()
        let filter = SCContentFilter(display: scDisplay,
                                      excludingApplications: await resolveOwnApplication(),
                                      exceptingWindows: [])
        let streamConfiguration = makeStreamConfiguration()
        let newStream = SCStream(filter: filter, configuration: streamConfiguration, delegate: self)
        try newStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: outputQueue)
        try newStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: outputQueue)
        try await newStream.startCapture()

        self.writer = newWriter
        self.videoInput = newVideoInput
        self.audioInput = newAudioInput
        self.stream = newStream
        sessionStarted = false
        recordSuccessfulRestart(file: outputURL.lastPathComponent, hostTime: CACurrentMediaTime())
    }

    /// Synchronous, like `markPaused()`/`markResumed()`/`resetPauseState()` above — taking
    /// `stateLock` directly inside an `async` function is unsupported under Swift 6
    /// concurrency checking, so every `async` caller routes through a small synchronous
    /// helper like this one instead.
    private func markRestartAttempted() -> Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        let alreadyAttempted = _hasAttemptedRestart
        _hasAttemptedRestart = true
        return alreadyAttempted
    }

    private func recordSuccessfulRestart(file: String, hostTime: Double) {
        stateLock.lock(); defer { stateLock.unlock() }
        _continuations.append(ScreenContinuation(file: file, startHostTime: hostTime))
        _streamError = nil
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
        guard !isPaused else { return }
        let offset = ptsOffset
        guard let shiftedBuffer = shifted(sampleBuffer, by: offset) else { return }
        if !sessionStarted {
            // The first frame does NOT necessarily predate every pause: `awaitFirstFrame()`'s
            // grace period lets `start()` return before any frame has arrived (a static
            // screen may legitimately produce none for a while), so a pause/resume cycle can
            // complete — growing `ptsOffset` off zero — before this branch ever runs. The
            // session must be anchored at the SAME shifted PTS this frame is appended at
            // (`anchorAndAppendTimes` below), or the first appended sample would land before
            // the writer's anchor and `AVAssetWriter` would silently drop it.
            let times = anchorAndAppendTimes(samplePTS: sampleBuffer.presentationTimeStamp, offset: offset)
            writer?.startSession(atSourceTime: times.anchor)
            sessionStarted = true
            let hostTime = CACurrentMediaTime()
            stateLock.lock()
            // A continuation starts a fresh writer session too, but the manifest's primary
            // screen anchor must remain the first file's anchor. Continuations carry their
            // own anchors in `_continuations`.
            if _startedAtHostTime == nil {
                _startedAtHostTime = hostTime
            }
            stateLock.unlock()
            resumeFirstFrameContinuation(with: .success(()))
        }
        videoInput.append(shiftedBuffer)
    }

    private func handleAudio(_ sampleBuffer: CMSampleBuffer) {
        guard sessionStarted, !isPaused else { return }
        guard let audioInput, audioInput.isReadyForMoreMediaData else { return }
        guard let shifted = shifted(sampleBuffer, by: ptsOffset) else { return }
        audioInput.append(shifted)
    }

    /// Returns a copy of `sampleBuffer` with `offset` subtracted from every timing entry's
    /// presentation (and, if valid, decode) timestamp — how a sample's PTS is shifted back
    /// by the accumulated paused duration before it reaches the writer. Returns the buffer
    /// unchanged when `offset` is zero (the common no-pause-yet case) rather than paying for
    /// a copy on every single sample.
    private func shifted(_ sampleBuffer: CMSampleBuffer, by offset: CMTime) -> CMSampleBuffer? {
        guard offset.isValid, offset != .zero else { return sampleBuffer }
        var timingCount: CMItemCount = 0
        CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: 0, arrayToFill: nil,
                                                entriesNeededOut: &timingCount)
        var timing = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: timingCount)
        guard CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: timingCount,
                                                       arrayToFill: &timing,
                                                       entriesNeededOut: nil) == noErr else { return sampleBuffer }
        for index in timing.indices {
            timing[index].presentationTimeStamp = CMTimeSubtract(timing[index].presentationTimeStamp, offset)
            if timing[index].decodeTimeStamp.isValid {
                timing[index].decodeTimeStamp = CMTimeSubtract(timing[index].decodeTimeStamp, offset)
            }
        }
        var shifted: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: sampleBuffer,
                                               sampleTimingEntryCount: timing.count, sampleTimingArray: &timing,
                                               sampleBufferOut: &shifted)
        return shifted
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

/// Internal signal used by `awaitFirstFrame()` to distinguish "grace period elapsed, no
/// frame yet" (not an error — caught and swallowed there) from a genuine stream failure
/// (propagated as-is). Never crosses `awaitFirstFrame()`'s own `do`/`catch`.
private struct FirstFrameGracePeriodElapsed: Error {}

/// Pure PTS math extracted out of `handleVideo` so the "the writer session must be anchored
/// at the SAME shifted timestamp the first sample is appended at" invariant is unit-testable
/// without a real `CMSampleBuffer`/`AVAssetWriter`. Both halves of the pair are identical by
/// construction (there is only one shifted PTS for a given sample); returning them as a
/// named pair documents at the call site that these two values must never diverge, rather
/// than leaving it as an easy-to-break "compute it twice, hope they match" convention.
/// Not `private` — exercised directly from `RecorderTests` via `@testable import Recorder`.
func anchorAndAppendTimes(samplePTS: CMTime, offset: CMTime) -> (anchor: CMTime, append: CMTime) {
    let shiftedPTS = CMTimeSubtract(samplePTS, offset)
    return (anchor: shiftedPTS, append: shiftedPTS)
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
