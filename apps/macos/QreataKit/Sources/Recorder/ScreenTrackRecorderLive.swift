import EditModel
import MediaEffects
import Foundation
import ScreenCaptureKit
import AVFoundation
import VideoToolbox
import QuartzCore
import os

/// Pure policy used by the live screen writer and unit tests.  Five seconds is intentionally
/// short: a force termination can only damage the current writer, while the prior chunks
/// have already passed `finishWriting()` and an atomic `recording.json` checkpoint.
enum ScreenChunkRotationPolicy {
    static let targetDurationSeconds = 5.0

    static func shouldRotate(chunkStartPTS: CMTime?, incomingPTS: CMTime,
                             targetDurationSeconds: Double = targetDurationSeconds) -> Bool {
        guard let chunkStartPTS, incomingPTS.isValid, chunkStartPTS.isValid else { return false }
        return CMTimeGetSeconds(CMTimeSubtract(incomingPTS, chunkStartPTS)) >= targetDurationSeconds
    }
}

/// AVAssetWriter and its inputs are deliberately retained as one object.  Rotation swaps
/// `activeChunk` on ScreenCaptureKit's serial output queue before the old object is sealed
/// on an async task, so no media callback ever needs to wait for `finishWriting()`.
private final class ScreenWriterChunk: @unchecked Sendable {
    let outputURL: URL
    let sequence: Int
    let writer: AVAssetWriter
    let videoInput: AVAssetWriterInput
    var normalizedStartPTS: CMTime?
    var timelineStartPTS: CMTime?
    var lastNormalizedPTS: CMTime?

    init(outputURL: URL, sequence: Int, writer: AVAssetWriter,
         videoInput: AVAssetWriterInput) {
        self.outputURL = outputURL
        self.sequence = sequence
        self.writer = writer
        self.videoInput = videoInput
    }
}

/// System audio deliberately has its own writer.  Keeping this independent from the
/// screen MP4 means a bad/late audio callback can never poison video recovery, and vice
/// versa.  It still receives PTS from the *same* SCStream/output queue as video.
private final class SystemAudioWriterChunk: @unchecked Sendable {
    let outputURL: URL
    let sequence: Int
    let writer: AVAssetWriter
    let audioInput: AVAssetWriterInput
    var normalizedStartPTS: CMTime?
    /// Session-clock position measured from the screen timeline origin.  Unlike the
    /// screen/camera local tracks this is already in session time, so no host-offset is
    /// applied when building/recovering the manifest.
    var timelineStartPTS: CMTime?
    var lastNormalizedPTS: CMTime?

    init(outputURL: URL, sequence: Int, writer: AVAssetWriter, audioInput: AVAssetWriterInput) {
        self.outputURL = outputURL
        self.sequence = sequence
        self.writer = writer
        self.audioInput = audioInput
    }
}

struct ScreenChunkFinalizationResult: Sendable {
    let track: RecordingTrack
    let sequence: Int
    let succeeded: Bool
}

/// A shared ScreenCaptureKit stream contains two independently recoverable roles.  A
/// failed `.m4a` must not discard sealed video chunks, and vice versa; only losing both
/// makes this recorder unusable to the session orchestrator.
func screenCaptureFinalizationSummary(_ results: [ScreenChunkFinalizationResult])
    -> (screenSucceeded: Bool, systemAudioSucceeded: Bool) {
    (results.contains { $0.track == .screen && $0.succeeded },
     results.contains { $0.track == .systemAudio && $0.succeeded })
}

/// Records the main display to video-only `.mp4` chunks and ScreenCaptureKit system audio
/// to independent `.m4a` chunks, via one shared `SCStream`.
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

    /// Re-resolves the exact selected source before the first writer and every SCK
    /// restart. It is intentionally a single factory seam so initial/restart filtering can
    /// never drift apart into different source semantics.
    private let captureSourceFactory: ScreenCaptureSourceFactory
    private let configuration: RecordingConfiguration
    private let dimensions: Dimensions
    private let outputQueue = DispatchQueue(label: "recorder.screen.output", qos: .userInitiated)
    private let outputQueueKey = DispatchSpecificKey<UInt8>()

    private var stream: SCStream?
    /// Accessed only on `outputQueue` except during the serialized stop path, after SCK has
    /// stopped sending callbacks.  A single `SCStream` stays alive while these writers roll.
    private var activeChunk: ScreenWriterChunk?
    private var activeSystemAudioChunk: SystemAudioWriterChunk?
    private var hasStartedMedia = false
    private var timelineOriginPTS: CMTime?
    /// Last complete screen pixel buffer.  SCK legitimately goes quiet when a desktop is
    /// static; audio still advances, so this retained frame lets a new chunk begin with the
    /// last known image at an audio-driven boundary instead of leaving one writer open for
    /// minutes.  It is duplicated only at a five-second boundary, never per audio sample.
    private var lastCompleteVideoBuffer: CMSampleBuffer?
    private var lastRawPrivacyFrame: CMSampleBuffer?
    private var lastAppliedElementRegions: [PrivacyRegion]?
    private var elementPrivacyProvider: ScreenElementPrivacyProviding?
    private var privacyCaptureFrame = CGRect.zero
    private lazy var recordingPrivacyRegions = configuration.privacyRegions ?? []
    private lazy var privacyProcessor = RecordingPrivacyProcessor()
    private var annotationProvider: ScreenAnnotationProviding?
    private var appliedAnnotationRevision: Int?
    private var appliedAnnotationSize = CGSize.zero
    private var annotationBlurRegions: [PrivacyRegion] = []
    private var nextScreenChunkSequence = 1
    private var nextSystemAudioChunkSequence = 1
    private var isStopping = false
    private var restartInFlight = false

    private let finalizationLock = NSLock()
    private var finalizationTasks: [Task<ScreenChunkFinalizationResult, Never>] = []

    private let chunkReporterLock = NSLock()
    private var chunkReporter: (@Sendable (TrackChunk) -> Void)?
    private let healthReporterLock = NSLock()
    private var healthReporter: (@Sendable (CaptureHealthEvent) -> Void)?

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
    private var _systemAudioWarning: String?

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

    /// Bounded restart count. Multiple transient SCK deaths can occur in one long recording;
    /// the cap prevents an endless loop when the underlying failure is persistent.
    private var _restartCount = 0

    /// Continuation segments started after a mid-recording restart — see `ScreenContinuation`'s
    /// doc comment. Read by `RecordingSession.stop()` to seed the manifest.
    private var _continuations: [ScreenContinuation] = []

    public var recordingWarning: String? {
        stateLock.lock(); defer { stateLock.unlock() }
        if let streamError = _streamError { return "stream stopped: \(streamError.localizedDescription)" }
        return _systemAudioWarning
    }

    public var screenContinuations: [ScreenContinuation] {
        stateLock.lock(); defer { stateLock.unlock() }
        return _continuations
    }

    public init(display: DisplayInfo, configuration: RecordingConfiguration, dimensions: Dimensions) {
        self.captureSourceFactory = ScreenCaptureSourceFactory(
            target: .display(CaptureDisplayTarget(displayID: display.displayID)))
        self.configuration = configuration
        self.dimensions = dimensions
        outputQueue.setSpecific(key: outputQueueKey, value: 1)
    }

    public init(captureSourceFactory: ScreenCaptureSourceFactory,
                configuration: RecordingConfiguration, dimensions: Dimensions) {
        self.captureSourceFactory = captureSourceFactory
        self.configuration = configuration
        self.dimensions = dimensions
        outputQueue.setSpecific(key: outputQueueKey, value: 1)
    }

    public func setChunkReporter(_ reporter: @escaping @Sendable (TrackChunk) -> Void) {
        chunkReporterLock.lock()
        chunkReporter = reporter
        chunkReporterLock.unlock()
    }

    public func setHealthReporter(_ reporter: @escaping @Sendable (CaptureHealthEvent) -> Void) {
        healthReporterLock.lock()
        healthReporter = reporter
        healthReporterLock.unlock()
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
            // Target identity is checked before AVAssetWriter touches disk. A missing
            // explicit display/window/app/area is an actionable start failure, never a
            // silent capture of the main display.
            let source = try await captureSourceFactory.resolve()
            try setUpWriter(outputURL: outputURL)
            try await setUpStream(source: source)
            try await awaitFirstFrame()
        } catch {
            cleanUpAfterStartFailure(outputURL: outputURL)
            if let sourceError = error as? CaptureTargetError {
                throw RecordingError.captureTarget(sourceError)
            }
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

    /// Builds the first writer. Subsequent rotations use the same construction while the
    /// current ScreenCaptureKit stream keeps delivering samples on `outputQueue`.
    private func setUpWriter(outputURL: URL) throws {
        activeChunk = try makeChunk(outputURL: outputURL, sequence: 0)
        activeSystemAudioChunk = try makeSystemAudioChunk(outputURL: systemAudioInitialURL(for: outputURL), sequence: 0)
        reportChunkOpen(activeChunk)
        reportSystemAudioChunkOpen(activeSystemAudioChunk)
    }

    private func setUpStream(source: LiveCaptureSource) async throws {
        let frame = source.cursorFrame.cgRect
        privacyCaptureFrame = CGRect(x: frame.minX, y: CGDisplayBounds(CGMainDisplayID()).height - frame.maxY,
                                     width: frame.width, height: frame.height)
        let streamConfiguration = makeStreamConfiguration(sourceRectInPoints: source.sourceRectInPoints)
        let stream = SCStream(filter: source.filter, configuration: streamConfiguration, delegate: self)
        self.stream = stream

        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: outputQueue)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: outputQueue)
        try await stream.startCapture()
        reportHealth(.connected(.screen, true))
        reportHealth(.connected(.systemAudio, true))
    }


    /// Undoes the writer/stream state built up before the failure so a retry at the same
    /// `outputURL` doesn't fail with a stale "file already exists" / already-writing error.
    private func cleanUpAfterStartFailure(outputURL: URL) {
        if activeChunk?.writer.status == .writing { activeChunk?.writer.cancelWriting() }
        if activeSystemAudioChunk?.writer.status == .writing { activeSystemAudioChunk?.writer.cancelWriting() }
        stream = nil
        activeChunk = nil
        activeSystemAudioChunk = nil
        hasStartedMedia = false
        timelineOriginPTS = nil
        lastCompleteVideoBuffer = nil
        lastRawPrivacyFrame = nil
        nextScreenChunkSequence = 1
        nextSystemAudioChunkSequence = 1
        isStopping = false
        stateLock.lock()
        _startedAtHostTime = nil
        _streamError = nil
        _systemAudioWarning = nil
        _paused = false
        _pauseBeganHost = nil
        _ptsOffset = .zero
        stateLock.unlock()
        // Defensive: normally already consumed by `handleVideo` or `awaitFirstFrame`'s own
        // timeout by the time a start failure lands here, but guard against any leak.
        resumeFirstFrameContinuation(with: .failure(RecordingError.deviceUnavailable("экран: старт не удался")))
        try? FileManager.default.removeItem(at: outputURL)
        try? FileManager.default.removeItem(at: systemAudioInitialURL(for: outputURL))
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
        await withCheckedContinuation { continuation in
            outputQueue.async { [self] in
                // The selection may have changed while paused. An idle desktop must
                // never seed the next chunk with the previous unprotected cached frame.
                refreshAnnotations(for: lastRawPrivacyFrame)
                if let elementPrivacyProvider {
                    if let tracked = elementPrivacyProvider.regions(in: privacyCaptureFrame, target: configuration.captureTarget),
                       let raw = lastRawPrivacyFrame {
                        lastCompleteVideoBuffer = privacyProcessor.process(raw, regions: protectedRegions(tracked))
                    } else { lastCompleteVideoBuffer = nil }
                } else if annotationProvider != nil, let raw = lastRawPrivacyFrame {
                    lastCompleteVideoBuffer = privacyProcessor.process(raw, regions: protectedRegions([]))
                }
                lastAppliedElementRegions = nil
                markResumed()
                continuation.resume()
            }
        }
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
        markStopping()
        Self.logger.info("screen stop: stopCapture begin")
        await stopCaptureWithTimeout()
        Self.logger.info("screen stop: stopCapture end")
        stream = nil
        reportHealth(.connected(.screen, false))
        reportHealth(.connected(.systemAudio, false))
        let activeAudioChunk = takeActiveSystemAudioChunkAfterOutputDrain()
        if let activeChunk = takeActiveChunkAfterOutputDrain() {
            // Video-only chunks need a terminal duplicate frame when a static desktop's
            // last meaningful progress came from audio.  Previously the embedded audio
            // track happened to extend the MP4 duration; with separate `.m4a` files we
            // make that hold explicit so the screen timeline never collapses to 1 frame.
            if let audioEnd = activeAudioChunk?.lastNormalizedPTS {
                appendFrozenFrame(to: activeChunk, at: audioEnd)
            }
            seal(activeChunk, endPTS: activeChunk.lastNormalizedPTS)
        }
        if let activeAudioChunk {
            sealSystemAudio(activeAudioChunk, endPTS: activeAudioChunk.lastNormalizedPTS)
        }
        try await waitForOutstandingFinalizations()

        // Defensive: this instance isn't reused across recordings, but leaving stale pause
        // state behind after finalize invites exactly the kind of "worked in the repro I
        // tested, silently wrong the next time" bug this whole feature is about.
        resetPauseState()

        // Deliberately NOT thrown: a non-nil `streamError` here means SCK's stream died
        // mid-recording, but `finishWriting` above still succeeded — the file on disk is a
        // valid, usable (if shorter-than-requested) recording. Throwing here used to collapse
        // that into an indistinguishable-from-"no usable file at all" failure up the chain
        // (the real incident this fixes: a 15-minute recording where only the screen track
        // died at ~380s, camera/mic ran the full 15.6 minutes, and the whole recording was
        // reported as lost). `recordingWarning` carries this forward as a non-fatal signal
        // instead — `RecordingSession.stop()` reads it to produce a partial-success verdict.
    }

    private func markStopping() {
        stateLock.lock(); defer { stateLock.unlock() }
        isStopping = true
    }

    /// `stopCapture()` only tells SCK to stop; callbacks already enqueued on its sample
    /// queue can still be appending while the caller resumes.  Drain that exact serial queue
    /// before detaching the active writer so final samples cannot race a `markAsFinished()`.
    private func takeActiveChunkAfterOutputDrain() -> ScreenWriterChunk? {
        let take: () -> ScreenWriterChunk? = {
            let chunk = self.activeChunk
            self.activeChunk = nil
            return chunk
        }
        if DispatchQueue.getSpecific(key: outputQueueKey) != nil { return take() }
        return outputQueue.sync(execute: take)
    }

    private func takeActiveSystemAudioChunkAfterOutputDrain() -> SystemAudioWriterChunk? {
        let take: () -> SystemAudioWriterChunk? = {
            let chunk = self.activeSystemAudioChunk
            self.activeSystemAudioChunk = nil
            return chunk
        }
        if DispatchQueue.getSpecific(key: outputQueueKey) != nil { return take() }
        return outputQueue.sync(execute: take)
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
        let wasMidRecording = reserveUnexpectedStreamDeath(for: stream, error: error)
        stateLock.lock()
        let stopping = isStopping
        stateLock.unlock()
        guard !stopping else { return }
        reportHealth(.failed(.screen, message: error.localizedDescription))
        reportHealth(.failed(.systemAudio, message: error.localizedDescription))
        Self.logger.fault("screen: SCStream died \(wasMidRecording ? "mid-recording" : "during start"): \(String(describing: error), privacy: .public)")
        FileLog.log("ScreenTrackRecorderLive.didStopWithError: SCStream died \(wasMidRecording ? "mid-recording" : "during start"): \(String(describing: error))")
        // Stream death while `awaitFirstFrame()` is still waiting must not wait out the
        // grace-period timer — resume immediately so `start()` fails right away instead of
        // up to `firstFrameTimeout` seconds later. No-op if nothing is waiting (continuation
        // already nil, e.g. a frame already arrived or the timer already fired).
        resumeFirstFrameContinuation(with: .failure(mapStartError(error)))

        // Only a death AFTER the writer session actually started is worth restarting —
        // a death during `start()` itself is already handled as a start failure above (this
        // instance is about to be torn down by `cleanUpAfterStartFailure`, not `stop()`).
        guard wasMidRecording else { return }
        Task { [weak self] in
            await self?.handleStreamDeathMidRecording(stopCurrentStream: false)
        }
    }

    /// Runtime watchdog entry point for the failure mode where SCK stops delivering any
    /// callback but never calls `didStopWithError`. The app requires multiple stale health
    /// ticks before invoking this; the recorder still owns the bounded restart budget and
    /// serializes this path with delegate-driven recovery.
    public func recoverStalledStream() async {
        guard reserveWatchdogRecovery() else { return }
        reportHealth(.failed(.screen, message: "screen stream stalled"))
        await handleStreamDeathMidRecording(stopCurrentStream: true)
    }

    private func reserveWatchdogRecovery() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        let eligible = !isStopping && !_paused && stream != nil && hasStartedMedia
        if eligible {
            _streamError = NSError(domain: "ru.qreata.studio.capture", code: 1001,
                                   userInfo: [NSLocalizedDescriptionKey: "screen stream stalled"])
        }
        return eligible
    }

    /// The real incident this closes: SCK's delegate fired `didStopWithError` at ~380s into
    /// a 15.6-minute recording and NOTHING reacted until `stop()` ran minutes later — the
    /// screen writer was still technically "open" the whole time, so `finishWriting` at stop
    /// happened to still produce a valid (if truncated) file, but only by luck. Reacting here,
    /// immediately, means: (1) the current segment is finalized cleanly right at the death
    /// point instead of however `stop()` eventually finds it, and (2) a bounded automatic
    /// restart is attempted into a continuation file, so a transient stream death
    /// the incident log was macOS itself stopping the transmission) doesn't have to cost the
    /// rest of the recording at all.
    private func handleStreamDeathMidRecording(stopCurrentStream: Bool) async {
        guard let attempt = reserveRestartAttempt() else {
            FileLog.log("ScreenTrackRecorderLive.handleStreamDeathMidRecording: restart budget exhausted — giving up, screen stays partial from this death point")
            return
        }
        guard let originalOutputURL else {
            FileLog.log("ScreenTrackRecorderLive.handleStreamDeathMidRecording: no original output URL recorded, cannot restart")
            return
        }

        // A delegate-reported stream is already dead. A watchdog-detected stall still owns
        // a live SCStream object, so stop it with the existing bounded timeout before the
        // writer and stream are replaced. Late callbacks are drained below.
        if stopCurrentStream { await stopCaptureWithTimeout() }

        let activeAudioChunk = takeActiveSystemAudioChunkAfterOutputDrain()
        if let activeChunk = takeActiveChunkAfterOutputDrain() {
            if let audioEnd = activeAudioChunk?.lastNormalizedPTS {
                appendFrozenFrame(to: activeChunk, at: audioEnd)
            }
            seal(activeChunk, endPTS: activeChunk.lastNormalizedPTS)
        }
        if let activeAudioChunk {
            sealSystemAudio(activeAudioChunk, endPTS: activeAudioChunk.lastNormalizedPTS)
        }
        try? await waitForOutstandingFinalizations()
        stream = nil

        let continuationURL = RecordingContinuation.continuationURL(for: originalOutputURL, attempt: attempt)
        Self.logger.error("screen: attempting automatic restart into \(continuationURL.lastPathComponent, privacy: .public)")
        FileLog.log("ScreenTrackRecorderLive.handleStreamDeathMidRecording: attempting restart into \(continuationURL.lastPathComponent)")
        do {
            try await restartCapture(outputURL: continuationURL)
            reportHealth(.connected(.screen, true))
            reportHealth(.connected(.systemAudio, true))
            FileLog.log("ScreenTrackRecorderLive.handleStreamDeathMidRecording: restart succeeded, screen capture resumed into \(continuationURL.lastPathComponent)")
        } catch {
            reportHealth(.failed(.screen, message: error.localizedDescription))
            reportHealth(.failed(.systemAudio, message: error.localizedDescription))
            FileLog.log("ScreenTrackRecorderLive.handleStreamDeathMidRecording: restart failed: \(String(describing: error)) — continuing recording with camera/mic only, screen stays partial")
            Self.logger.error("screen: automatic restart failed: \(String(describing: error), privacy: .public)")
        }
        endRestartAttempt()
    }

    /// Builds a fresh writer + stream only after a true ScreenCaptureKit stream death.
    /// Ordinary five-second rotation never stops or recreates SCK. On success, records a
    /// `ScreenContinuation` with a fresh host-time anchor and clears `_streamError` — capture
    /// is healthy again, so `stop()`/`recordingWarning` should stop reporting the earlier death.
    private func restartCapture(outputURL: URL) async throws {
        try? FileManager.default.removeItem(at: outputURL)
        // Revalidate first. In particular, a window/app that disappeared during a stream
        // interruption must not cause the continuation to silently capture another source.
        let source = try await captureSourceFactory.resolve()
        let captureFrame = source.cursorFrame.cgRect
        privacyCaptureFrame = CGRect(x: captureFrame.minX, y: CGDisplayBounds(CGMainDisplayID()).height - captureFrame.maxY,
                                     width: captureFrame.width, height: captureFrame.height)
        let newChunk = try makeChunk(outputURL: outputURL, sequence: reserveScreenChunkSequence())
        let newAudioChunk = try makeSystemAudioChunk(outputURL: systemAudioInitialURL(for: outputURL),
                                                      sequence: reserveSystemAudioChunkSequence())
        let streamConfiguration = makeStreamConfiguration(sourceRectInPoints: source.sourceRectInPoints)
        let newStream = SCStream(filter: source.filter, configuration: streamConfiguration, delegate: self)
        try newStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: outputQueue)
        try newStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: outputQueue)
        activeChunk = newChunk
        activeSystemAudioChunk = newAudioChunk
        reportChunkOpen(newChunk)
        reportSystemAudioChunkOpen(newAudioChunk)
        self.stream = newStream
        do {
            try await newStream.startCapture()
        } catch {
            activeChunk = nil
            activeSystemAudioChunk = nil
            self.stream = nil
            newChunk.writer.cancelWriting()
            newAudioChunk.writer.cancelWriting()
            report(TrackChunk(track: .screen, file: newChunk.outputURL.lastPathComponent,
                              sequence: newChunk.sequence, lifecycle: .failed))
            report(TrackChunk(track: .systemAudio, file: newAudioChunk.outputURL.lastPathComponent,
                              sequence: newAudioChunk.sequence, lifecycle: .failed))
            throw error
        }
        recordSuccessfulRestart(file: outputURL.lastPathComponent, hostTime: CACurrentMediaTime())
    }

    /// Synchronous, like `markPaused()`/`markResumed()`/`resetPauseState()` above — taking
    /// `stateLock` directly inside an `async` function is unsupported under Swift 6
    /// concurrency checking, so every `async` caller routes through a small synchronous
    /// helper like this one instead.
    private func reserveRestartAttempt() -> Int? {
        stateLock.lock(); defer { stateLock.unlock() }
        guard !isStopping, !restartInFlight,
              ScreenRestartPolicy.decide(attemptsMade: _restartCount) == .attempt else { return nil }
        _restartCount += 1
        restartInFlight = true
        return _restartCount
    }

    private func endRestartAttempt() {
        stateLock.lock(); defer { stateLock.unlock() }
        restartInFlight = false
    }

    private func reserveUnexpectedStreamDeath(for stoppedStream: SCStream, error: Error) -> Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        guard !isStopping, stoppedStream === stream else { return false }
        _streamError = error
        return hasStartedMedia
    }

    private func recordSuccessfulRestart(file: String, hostTime: Double) {
        stateLock.lock(); defer { stateLock.unlock() }
        _continuations.append(ScreenContinuation(file: file, startHostTime: hostTime))
        _streamError = nil
    }

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                        of type: SCStreamOutputType) {
        guard sampleBuffer.isValid else {
            switch type {
            case .screen: reportHealth(.dropped(.screen, count: 1))
            case .audio: reportHealth(.dropped(.systemAudio, count: 1))
            default: break
            }
            return
        }
        switch type {
        case .screen:
            autoreleasepool { handleVideo(sampleBuffer) }
        case .audio:
            handleAudio(sampleBuffer)
        case .microphone:
            break
        @unknown default:
            break
        }
    }

    public func setElementPrivacyProvider(_ provider: ScreenElementPrivacyProviding) async {
        await withCheckedContinuation { continuation in
            outputQueue.async { [self] in
                elementPrivacyProvider = provider
                continuation.resume()
            }
        }
    }

    public func setAnnotationProvider(_ provider: ScreenAnnotationProviding) async {
        await withCheckedContinuation { continuation in
            outputQueue.async { [self] in
                annotationProvider = provider
                appliedAnnotationRevision = nil
                continuation.resume()
            }
        }
    }

    private func protectedRegions(_ tracked: [PrivacyRegion]) -> [PrivacyRegion] {
        recordingPrivacyRegions + tracked + annotationBlurRegions
    }

    /// Re-renders the drawing overlay when the tools' revision (or the frame size) moved.
    /// `outputQueue` only.
    private func refreshAnnotations(for sample: CMSampleBuffer?) {
        guard let annotationProvider, let buffer = sample?.imageBuffer else { return }
        let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        guard annotationProvider.annotationRevision != appliedAnnotationRevision || size != appliedAnnotationSize else { return }
        let snapshot = annotationProvider.annotationSnapshot(in: privacyCaptureFrame)
        appliedAnnotationRevision = snapshot.revision
        appliedAnnotationSize = size
        annotationBlurRegions = snapshot.blurRegions
        privacyProcessor.overlay = AnnotationRenderer.overlay(snapshot.annotations, size: size)
    }

    public func updatePrivacyRegions(_ regions: [PrivacyRegion]) async {
        await withCheckedContinuation { continuation in
            outputQueue.async { [self] in
                recordingPrivacyRegions = regions
                refreshAnnotations(for: lastRawPrivacyFrame)
                // Never reuse an old, unprotected idle/rotation frame after a change.
                let tracked = elementPrivacyProvider?.regions(in: privacyCaptureFrame, target: configuration.captureTarget)
                if elementPrivacyProvider != nil && tracked == nil {
                    lastCompleteVideoBuffer = nil
                } else {
                    lastCompleteVideoBuffer = lastRawPrivacyFrame.flatMap {
                        privacyProcessor.process($0, regions: protectedRegions(tracked ?? []))
                    }
                }
                continuation.resume()
            }
        }
    }

    private func handleVideo(_ sampleBuffer: CMSampleBuffer) {
        let complete = isCompleteVideoFrame(sampleBuffer)
        // Keep only the latest raw frame in memory while selecting elements on pause.
        // Resume must not apply current element coordinates to an older desktop image.
        if complete { lastRawPrivacyFrame = sampleBuffer }
        guard complete, !isPaused else {
            if !isPaused {
                if screenFrameStatus(sampleBuffer) == .idle {
                    // An idle callback proves the SCK transport is alive even though there
                    // is no new pixel content to append. Without this heartbeat a perfectly
                    // static desktop looks identical to a hung stream to the watchdog.
                    reportHealth(.heartbeat(.screen))
                    // Selection/tracking can change while SCK reports an idle desktop.
                    // Re-render the retained pixels once at the idle callback's timestamp.
                    // The same applies to drawings: the tools' overlay windows are excluded
                    // from capture, so a new stroke never produces a frame by itself.
                    if let raw = lastRawPrivacyFrame {
                        var stale = annotationProvider.map { $0.annotationRevision != appliedAnnotationRevision } ?? false
                        if !stale, let provider = elementPrivacyProvider,
                           let regions = provider.regions(in: privacyCaptureFrame, target: configuration.captureTarget) {
                            stale = regions != lastAppliedElementRegions
                        }
                        if stale, let refreshed = shifted(raw, by: CMTimeSubtract(raw.presentationTimeStamp, sampleBuffer.presentationTimeStamp)) {
                            handleVideo(refreshed)
                        }
                    }
                } else {
                    reportHealth(.dropped(.screen, count: 1))
                }
            }
            return
        }
        // A pending privacy lookup must not be interpreted as a dead SCK transport.
        reportHealth(.heartbeat(.screen))
        let tracked: [PrivacyRegion]
        if let elementPrivacyProvider {
            guard let resolved = elementPrivacyProvider.regions(in: privacyCaptureFrame, target: configuration.captureTarget) else {
                reportHealth(.dropped(.screen, count: 1)); return
            }
            tracked = resolved
        } else { tracked = [] }
        refreshAnnotations(for: sampleBuffer)
        guard let sampleBuffer = privacyProcessor.process(sampleBuffer, regions: protectedRegions(tracked)) else {
            reportHealth(.dropped(.screen, count: 1))
            return
        }
        lastCompleteVideoBuffer = sampleBuffer
        lastAppliedElementRegions = tracked
        let offset = ptsOffset
        let normalizedPTS = CMTimeSubtract(sampleBuffer.presentationTimeStamp, offset)
        guard normalizedPTS.isValid else { reportHealth(.dropped(.screen, count: 1)); return }
        reportHealth(.sample(.screen, bytes: Int64(max(0, CMSampleBufferGetTotalSampleSize(sampleBuffer)))))
        if let current = activeChunk,
           current.normalizedStartPTS != nil,
           ScreenChunkRotationPolicy.shouldRotate(chunkStartPTS: current.normalizedStartPTS,
                                                  incomingPTS: normalizedPTS) {
            rotate(beforeAt: normalizedPTS)
        }
        guard let chunk = activeChunk else { return }
        startChunkIfNeeded(chunk, normalizedPTS: normalizedPTS)
        guard screenCanAppendPTS(normalizedPTS, start: chunk.normalizedStartPTS, last: chunk.lastNormalizedPTS),
              chunk.videoInput.isReadyForMoreMediaData,
              let rebased = shifted(sampleBuffer,
                                    by: screenChunkRebaseOffset(pauseOffset: offset,
                                                                chunkStartPTS: chunk.normalizedStartPTS ?? normalizedPTS)) else {
            reportHealth(.dropped(.screen, count: 1))
            return
        }
        if chunk.videoInput.append(rebased) {
            noteAppendedMediaPTS(normalizedPTS, for: chunk)
        } else {
            reportHealth(.failed(.screen, message: chunk.writer.error?.localizedDescription ?? "screen append failed"))
        }
    }

    private func handleAudio(_ sampleBuffer: CMSampleBuffer) {
        guard !isPaused else { return }
        let offset = ptsOffset
        let normalizedPTS = CMTimeSubtract(sampleBuffer.presentationTimeStamp, offset)
        // Screen video stays video-only.  Audio still drives its rotation on a static
        // desktop so the current video MP4 can be sealed within the five-second budget.
        if let chunk = activeChunk, let chunkStart = chunk.normalizedStartPTS,
           ScreenChunkRotationPolicy.shouldRotate(chunkStartPTS: chunkStart, incomingPTS: normalizedPTS),
           let frozenFrame = lastCompleteVideoBuffer {
            rotate(beforeAudioAt: normalizedPTS, frozenFrame: frozenFrame)
        }
        reportHealth(.sample(.systemAudio, bytes: Int64(max(0, CMSampleBufferGetTotalSampleSize(sampleBuffer)))))
        reportHealth(.audioLevel(.systemAudio, CaptureHealthAudioLevel.peak(sampleBuffer: sampleBuffer)))
        // A screen writer's origin is the canonical session zero.  SCK can deliver an
        // audio preroll first; dropping it is preferable to inventing a separate clock
        // that would shift every later chunk.  The next audio sample starts the `.m4a`.
        guard let origin = timelineOriginPTS else {
            reportHealth(.dropped(.systemAudio, count: 1))
            return
        }
        guard CMTimeCompare(normalizedPTS, origin) >= 0 else {
            reportHealth(.dropped(.systemAudio, count: 1))
            return
        }
        if let active = activeSystemAudioChunk, let start = active.normalizedStartPTS,
           ScreenChunkRotationPolicy.shouldRotate(chunkStartPTS: start, incomingPTS: normalizedPTS) {
            rotateSystemAudio(beforeAt: normalizedPTS)
        }
        guard let active = activeSystemAudioChunk else {
            reportHealth(.dropped(.systemAudio, count: 1))
            return
        }
        startSystemAudioChunkIfNeeded(active, normalizedPTS: normalizedPTS)
        guard let activeStart = active.normalizedStartPTS,
              active.audioInput.isReadyForMoreMediaData else {
            reportHealth(.dropped(.systemAudio, count: 1))
            return
        }
        guard let rebased = shifted(sampleBuffer,
                                    by: chunkRebaseOffset(pauseOffset: offset,
                                                          chunkStartPTS: activeStart)) else {
            reportHealth(.dropped(.systemAudio, count: 1))
            return
        }
        if active.audioInput.append(rebased) {
            active.lastNormalizedPTS = screenLatestAppendedMediaPTS(current: active.lastNormalizedPTS,
                                                                      appended: normalizedPTS)
        } else {
            reportHealth(.failed(.systemAudio, message: active.writer.error?.localizedDescription ?? "system audio append failed"))
        }
    }

    private func makeChunk(outputURL: URL, sequence: Int) throws -> ScreenWriterChunk {
        let writer = try makeWriter(outputURL: outputURL)
        let videoInput = makeVideoInput()
        guard writer.canAdd(videoInput) else {
            throw RecordingError.writerFailed("cannot add screen video input")
        }
        writer.add(videoInput)
        guard writer.startWriting() else {
            throw RecordingError.writerFailed(writer.error?.localizedDescription ?? "startWriting failed")
        }
        return ScreenWriterChunk(outputURL: outputURL, sequence: sequence, writer: writer,
                                 videoInput: videoInput)
    }

    private func makeSystemAudioChunk(outputURL: URL, sequence: Int) throws -> SystemAudioWriterChunk {
        let writer = try makeAudioWriter(outputURL: outputURL)
        let audioInput = makeAudioInput()
        guard writer.canAdd(audioInput) else {
            throw RecordingError.writerFailed("cannot add system audio input")
        }
        writer.add(audioInput)
        guard writer.startWriting() else {
            throw RecordingError.writerFailed(writer.error?.localizedDescription ?? "system audio startWriting failed")
        }
        return SystemAudioWriterChunk(outputURL: outputURL, sequence: sequence, writer: writer, audioInput: audioInput)
    }

    /// Starts every MP4 at zero and rebases all video/audio PTS against this exact boundary.
    /// `timelineOriginPTS` is never reset on rotation, so journal times remain contiguous
    /// and exclude the same pause offsets used by the writer samples.
    private func startChunkIfNeeded(_ chunk: ScreenWriterChunk, normalizedPTS: CMTime) {
        guard chunk.normalizedStartPTS == nil else { return }
        chunk.normalizedStartPTS = normalizedPTS
        if timelineOriginPTS == nil { timelineOriginPTS = normalizedPTS }
        let origin = timelineOriginPTS ?? normalizedPTS
        chunk.timelineStartPTS = CMTimeSubtract(normalizedPTS, origin)
        chunk.writer.startSession(atSourceTime: .zero)
        stateLock.lock()
        hasStartedMedia = true
        if _startedAtHostTime == nil { _startedAtHostTime = CACurrentMediaTime() }
        stateLock.unlock()
        reportChunkOpen(chunk)
        resumeFirstFrameContinuation(with: .success(()))
    }

    private func startSystemAudioChunkIfNeeded(_ chunk: SystemAudioWriterChunk, normalizedPTS: CMTime) {
        guard chunk.normalizedStartPTS == nil, let origin = timelineOriginPTS else { return }
        chunk.normalizedStartPTS = normalizedPTS
        chunk.timelineStartPTS = CMTimeSubtract(normalizedPTS, origin)
        chunk.writer.startSession(atSourceTime: .zero)
        reportSystemAudioChunkOpen(chunk)
    }

    private func rotate(beforeAt normalizedPTS: CMTime) {
        guard let outgoing = activeChunk else { return }
        do {
            let next = try makeChunk(outputURL: rotatedChunkURL(after: outgoing), sequence: reserveScreenChunkSequence())
            activeChunk = next
            startChunkIfNeeded(next, normalizedPTS: normalizedPTS)
            // The new writer is live before the old one is asked to finish.  `seal` runs
            // independently, so SCStream never pauses or restarts at this boundary.
            // The first frame at the boundary belongs to the new writer, but the old
            // frame's encoded duration normally reaches that same instant.  Declare the
            // boundary (rather than its prior frame PTS) so the session composition does
            // not manufacture a one-frame gap at every 30/60fps rotation.
            seal(outgoing, endPTS: normalizedPTS)
        } catch {
            Self.logger.error("screen: could not rotate writer; preserving active chunk: \(String(describing: error), privacy: .public)")
            FileLog.log("ScreenTrackRecorderLive.rotate: writer rotation failed: \(String(describing: error))")
        }
    }

    /// Audio continues while a static desktop produces no new screen samples.  At an
    /// audio-driven boundary we inject the last complete pixel buffer at t=0 of the next
    /// writer, which makes that MP4 independently playable and keeps data-at-risk bounded
    /// even for a silent-looking but long-running recording.
    private func rotate(beforeAudioAt normalizedPTS: CMTime, frozenFrame: CMSampleBuffer) {
        guard let outgoing = activeChunk else { return }
        do {
            let next = try makeChunk(outputURL: rotatedChunkURL(after: outgoing), sequence: reserveScreenChunkSequence())
            // Give the outgoing video-only MP4 a real frame at its terminal boundary.
            // Without this, a static display creates a one-frame MP4 even though the
            // journal correctly says five seconds, and the resolver turns most of it into
            // a gap after probing the file's actual duration.
            appendFrozenFrame(to: outgoing, at: normalizedPTS, frozenFrame: frozenFrame)
            activeChunk = next
            startChunkIfNeeded(next, normalizedPTS: normalizedPTS)
            guard next.videoInput.isReadyForMoreMediaData,
                  let atZero = shifted(frozenFrame, by: frozenFrame.presentationTimeStamp) else {
                activeChunk = outgoing
                next.writer.cancelWriting()
                report(TrackChunk(track: .screen, file: next.outputURL.lastPathComponent,
                                  sequence: next.sequence, lifecycle: .failed,
                                  sessionStartSeconds: next.timelineStartPTS.map(CMTimeGetSeconds)))
                return
            }
            guard next.videoInput.append(atZero) else {
                activeChunk = outgoing
                next.writer.cancelWriting()
                report(TrackChunk(track: .screen, file: next.outputURL.lastPathComponent,
                                  sequence: next.sequence, lifecycle: .failed,
                                  sessionStartSeconds: next.timelineStartPTS.map(CMTimeGetSeconds)))
                reportHealth(.failed(.screen, message: "Could not seed screen chunk"))
                return
            }
            noteAppendedMediaPTS(normalizedPTS, for: next)
            seal(outgoing, endPTS: normalizedPTS)
        } catch {
            Self.logger.error("screen: could not audio-rotate writer; preserving active chunk: \(String(describing: error), privacy: .public)")
            FileLog.log("ScreenTrackRecorderLive.rotate(audio): writer rotation failed: \(String(describing: error))")
        }
    }

    private func appendFrozenFrame(to chunk: ScreenWriterChunk, at normalizedPTS: CMTime,
                                   frozenFrame: CMSampleBuffer? = nil) {
        guard let start = chunk.normalizedStartPTS,
              screenCanAppendPTS(normalizedPTS, start: start, last: chunk.lastNormalizedPTS),
              chunk.videoInput.isReadyForMoreMediaData,
              let frame = frozenFrame ?? lastCompleteVideoBuffer else { return }
        let localTime = CMTimeSubtract(normalizedPTS, start)
        let offset = CMTimeSubtract(frame.presentationTimeStamp, localTime)
        guard let rebased = shifted(frame, by: offset), chunk.videoInput.append(rebased) else { return }
        noteAppendedMediaPTS(normalizedPTS, for: chunk)
    }

    private func rotatedChunkURL(after chunk: ScreenWriterChunk) -> URL {
        // Always derive siblings from the original target. Chaining from the prior file
        // produces `screen-chunk-0001-chunk-0002.mp4`, which is neither stable nor pleasant
        // for repair tooling. Continuation streams retain their own base only after an SCK
        // death, but ordinary capture gets the predictable screen-chunk-N convention.
        let base = (originalOutputURL ?? chunk.outputURL).deletingPathExtension()
        let suffix = String(format: "-chunk-%04d", nextScreenChunkSequence)
        return base.deletingLastPathComponent()
            .appendingPathComponent(base.lastPathComponent + suffix)
            .appendingPathExtension("mp4")
    }

    private func systemAudioInitialURL(for screenURL: URL) -> URL {
        let screenBase = screenURL.deletingPathExtension()
        let screenName = screenBase.lastPathComponent
        let audioName: String
        if screenName == "screen" {
            audioName = "system-audio"
        } else if screenName.hasPrefix("screen") {
            audioName = "system-audio" + String(screenName.dropFirst("screen".count))
        } else {
            audioName = "system-audio-" + screenName
        }
        return screenBase.deletingLastPathComponent()
            .appendingPathComponent(audioName)
            .appendingPathExtension("m4a")
    }

    private func rotatedSystemAudioChunkURL(after chunk: SystemAudioWriterChunk) -> URL {
        let initial = systemAudioInitialURL(for: originalOutputURL ?? chunk.outputURL)
        let base = initial.deletingPathExtension()
        let suffix = String(format: "-chunk-%04d", nextSystemAudioChunkSequence)
        return base.deletingLastPathComponent()
            .appendingPathComponent(base.lastPathComponent + suffix)
            .appendingPathExtension("m4a")
    }

    private func rotateSystemAudio(beforeAt normalizedPTS: CMTime) {
        guard let outgoing = activeSystemAudioChunk else { return }
        do {
            let next = try makeSystemAudioChunk(outputURL: rotatedSystemAudioChunkURL(after: outgoing),
                                                sequence: reserveSystemAudioChunkSequence())
            activeSystemAudioChunk = next
            startSystemAudioChunkIfNeeded(next, normalizedPTS: normalizedPTS)
            sealSystemAudio(outgoing, endPTS: normalizedPTS)
        } catch {
            Self.logger.error("system audio: could not rotate writer: \(String(describing: error), privacy: .public)")
            FileLog.log("ScreenTrackRecorderLive.rotateSystemAudio: \(String(describing: error))")
        }
    }

    private func reserveScreenChunkSequence() -> Int {
        defer { nextScreenChunkSequence += 1 }
        return nextScreenChunkSequence
    }

    private func reserveSystemAudioChunkSequence() -> Int {
        defer { nextSystemAudioChunkSequence += 1 }
        return nextSystemAudioChunkSequence
    }

    private func reportChunkOpen(_ chunk: ScreenWriterChunk?) {
        guard let chunk else { return }
        report(TrackChunk(track: .screen, file: chunk.outputURL.lastPathComponent,
                          sequence: chunk.sequence, lifecycle: .open,
                          sessionStartSeconds: chunk.timelineStartPTS.map(CMTimeGetSeconds)))
    }

    private func reportSystemAudioChunkOpen(_ chunk: SystemAudioWriterChunk?) {
        guard let chunk else { return }
        report(TrackChunk(track: .systemAudio, file: chunk.outputURL.lastPathComponent,
                          sequence: chunk.sequence, lifecycle: .open,
                          sessionStartSeconds: chunk.timelineStartPTS.map(CMTimeGetSeconds)))
    }

    private func seal(_ chunk: ScreenWriterChunk, endPTS: CMTime?) {
        chunk.videoInput.markAsFinished()
        let reporter = currentChunkReporter()
        let origin = timelineOriginPTS
        let start = chunk.timelineStartPTS.map(CMTimeGetSeconds)
        let end = endPTS.flatMap { endPTS -> Double? in
            guard let origin, endPTS.isValid else { return nil }
            return max(0, CMTimeGetSeconds(CMTimeSubtract(endPTS, origin)))
        }
        guard chunk.normalizedStartPTS != nil else {
            chunk.writer.cancelWriting()
            reporter?(TrackChunk(track: .screen, file: chunk.outputURL.lastPathComponent,
                                 sequence: chunk.sequence, lifecycle: .failed,
                                 sessionStartSeconds: start, sessionEndSeconds: end))
            return
        }
        let boxedChunk = UncheckedSendableBox(chunk)
        let task = Task<ScreenChunkFinalizationResult, Never> {
            var succeeded = false
            do {
                try await withStopStageTimeout(seconds: Self.stopStageTimeout) {
                    await boxedChunk.value.writer.finishWriting()
                }
                succeeded = boxedChunk.value.writer.status == .completed
            } catch {
                boxedChunk.value.writer.cancelWriting()
            }
            let bytes = (try? FileManager.default.attributesOfItem(atPath: boxedChunk.value.outputURL.path)[.size]) as? Int64
            let lifecycle: TrackChunkLifecycle = succeeded ? .finalized : .failed
            if !succeeded {
                FileLog.log("ScreenTrackRecorderLive.seal: \(boxedChunk.value.outputURL.lastPathComponent) failed: \(String(describing: boxedChunk.value.writer.error))")
            }
            reporter?(TrackChunk(track: .screen, file: boxedChunk.value.outputURL.lastPathComponent,
                                 sequence: boxedChunk.value.sequence, lifecycle: lifecycle,
                                 sessionStartSeconds: start, sessionEndSeconds: end,
                                 byteCount: succeeded ? bytes : nil))
            return ScreenChunkFinalizationResult(track: .screen, sequence: boxedChunk.value.sequence, succeeded: succeeded)
        }
        finalizationLock.lock()
        finalizationTasks.append(task)
        finalizationLock.unlock()
    }

    private func sealSystemAudio(_ chunk: SystemAudioWriterChunk, endPTS: CMTime?) {
        chunk.audioInput.markAsFinished()
        let reporter = currentChunkReporter()
        let origin = timelineOriginPTS
        let start = chunk.timelineStartPTS.map(CMTimeGetSeconds)
        let end = endPTS.flatMap { endPTS -> Double? in
            guard let origin, endPTS.isValid else { return nil }
            return max(0, CMTimeGetSeconds(CMTimeSubtract(endPTS, origin)))
        }
        guard chunk.normalizedStartPTS != nil else {
            chunk.writer.cancelWriting()
            reporter?(TrackChunk(track: .systemAudio, file: chunk.outputURL.lastPathComponent,
                                 sequence: chunk.sequence, lifecycle: .failed,
                                 sessionStartSeconds: start, sessionEndSeconds: end))
            return
        }
        let boxedChunk = UncheckedSendableBox(chunk)
        let task = Task<ScreenChunkFinalizationResult, Never> {
            var succeeded = false
            do {
                try await withStopStageTimeout(seconds: Self.stopStageTimeout) {
                    await boxedChunk.value.writer.finishWriting()
                }
                succeeded = boxedChunk.value.writer.status == .completed
            } catch {
                boxedChunk.value.writer.cancelWriting()
            }
            let bytes = (try? FileManager.default.attributesOfItem(atPath: boxedChunk.value.outputURL.path)[.size]) as? Int64
            reporter?(TrackChunk(track: .systemAudio, file: boxedChunk.value.outputURL.lastPathComponent,
                                 sequence: boxedChunk.value.sequence,
                                 lifecycle: succeeded ? .finalized : .failed,
                                 sessionStartSeconds: start, sessionEndSeconds: end,
                                 byteCount: succeeded ? bytes : nil))
            return ScreenChunkFinalizationResult(track: .systemAudio, sequence: boxedChunk.value.sequence, succeeded: succeeded)
        }
        finalizationLock.lock()
        finalizationTasks.append(task)
        finalizationLock.unlock()
    }

    private func waitForOutstandingFinalizations() async throws {
        let tasks = finalizationTaskSnapshot()
        guard !tasks.isEmpty else { return }
        let boxedTasks = UncheckedSendableBox(tasks)
        let results = try await withStopStageTimeout(seconds: Self.stopStageTimeout) {
            var results: [ScreenChunkFinalizationResult] = []
            for task in boxedTasks.value {
                let result = await task.value
                results.append(result)
            }
            return results
        }
        let summary = screenCaptureFinalizationSummary(results)
        if results.contains(where: { $0.track == .screen && !$0.succeeded }) {
            setSystemAudioWarning("some screen video chunks failed to finalize")
        } else if results.contains(where: { $0.track == .systemAudio && !$0.succeeded }) || !summary.systemAudioSucceeded {
            setSystemAudioWarning("system audio chunks failed to finalize")
        }
        guard summary.screenSucceeded || summary.systemAudioSucceeded else {
            throw RecordingError.writerFailed("screen and system audio chunk finalization failed")
        }
    }

    private func finalizationTaskSnapshot() -> [Task<ScreenChunkFinalizationResult, Never>] {
        finalizationLock.lock(); defer { finalizationLock.unlock() }
        return finalizationTasks
    }

    private func currentChunkReporter() -> (@Sendable (TrackChunk) -> Void)? {
        chunkReporterLock.lock(); defer { chunkReporterLock.unlock() }
        return chunkReporter
    }

    private func report(_ chunk: TrackChunk) {
        currentChunkReporter()?(chunk)
    }

    private func currentHealthReporter() -> (@Sendable (CaptureHealthEvent) -> Void)? {
        healthReporterLock.lock(); defer { healthReporterLock.unlock() }
        return healthReporter
    }

    private func reportHealth(_ event: CaptureHealthEvent) {
        currentHealthReporter()?(event)
    }

    private func setSystemAudioWarning(_ warning: String) {
        stateLock.lock(); defer { stateLock.unlock() }
        _systemAudioWarning = warning
    }

    /// A static screen can continue producing audio for seconds after its last new video
    /// frame.  The recovery descriptor must close at the newest successfully appended
    /// sample of either stream, otherwise force-stop recovery truncates audible tail media.
    private func noteAppendedMediaPTS(_ normalizedPTS: CMTime, for chunk: ScreenWriterChunk) {
        chunk.lastNormalizedPTS = screenLatestAppendedMediaPTS(current: chunk.lastNormalizedPTS,
                                                               appended: normalizedPTS)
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

/// Offset which converts an original ScreenCaptureKit PTS to a chunk-local PTS.  The first
/// term removes intentional pauses globally; the second term rebases this particular MP4
/// to zero.  Kept pure so a pause immediately before a rotation can be tested without SCK.
func screenChunkRebaseOffset(pauseOffset: CMTime, chunkStartPTS: CMTime) -> CMTime {
    chunkRebaseOffset(pauseOffset: pauseOffset, chunkStartPTS: chunkStartPTS)
}

/// Shared rebase equation for the video and physically separate system-audio writers.
func chunkRebaseOffset(pauseOffset: CMTime, chunkStartPTS: CMTime) -> CMTime {
    CMTimeAdd(pauseOffset, chunkStartPTS)
}

/// The chunk endpoint is the newest successfully appended stream sample, not merely the
/// last video frame.  Static desktops can have a long audio tail after the last new frame.
func screenLatestAppendedMediaPTS(current: CMTime?, appended: CMTime) -> CMTime? {
    guard appended.isValid else { return current }
    guard let current, current.isValid else { return appended }
    return CMTimeCompare(appended, current) > 0 ? appended : current
}

private func makeWriter(outputURL: URL) throws -> AVAssetWriter {
    do {
        return try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
    } catch {
        throw RecordingError.writerFailed(error.localizedDescription)
    }
}

private func makeAudioWriter(outputURL: URL) throws -> AVAssetWriter {
    do {
        return try AVAssetWriter(outputURL: outputURL, fileType: .m4a)
    } catch {
        throw RecordingError.writerFailed(error.localizedDescription)
    }
}

private func makeVideoSettings(dimensions: Dimensions, videoBitrate: Int) -> [String: Any] {
    [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: dimensions.width,
        AVVideoHeightKey: dimensions.height,
        // A software fallback at 2160p can starve the capture queues. Fail explicitly
        // if the hardware encoder is unavailable instead of overloading the machine.
        AVVideoEncoderSpecificationKey: [
            kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: true,
            kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder as String: dimensions.height >= 2160
        ],
        AVVideoCompressionPropertiesKey: [
            AVVideoAverageBitRateKey: videoBitrate,
            // Live rolling chunks should not retain reference frames for reordering.
            AVVideoAllowFrameReorderingKey: false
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
    screenFrameStatus(sampleBuffer) == .complete
}

private func screenFrameStatus(_ sampleBuffer: CMSampleBuffer) -> SCFrameStatus? {
    guard let attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
          let attachments = attachmentsArray.first,
          let statusRawValue = attachments[.status] as? Int,
          let status = SCFrameStatus(rawValue: statusRawValue) else {
        return nil
    }
    return status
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

    func makeStreamConfiguration(sourceRectInPoints: CGRect? = nil) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = dimensions.width
        configuration.height = dimensions.height
        configuration.showsCursor = false
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: Int32(self.configuration.fps))
        configuration.capturesAudio = true
        if let sourceRectInPoints {
            configuration.sourceRect = sourceRectInPoints
        }
        return configuration
    }
}

/// Audio and video callbacks share a queue, but their source clocks may arrive out of order.
func screenCanAppendPTS(_ incoming: CMTime, start: CMTime?, last: CMTime?) -> Bool {
    guard incoming.isNumeric else { return false }
    if let start, CMTimeCompare(incoming, start) < 0 { return false }
    if let last, CMTimeCompare(incoming, last) <= 0 { return false }
    return true
}
