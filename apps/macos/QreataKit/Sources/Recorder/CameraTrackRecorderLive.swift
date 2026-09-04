import AVFoundation
import EditModel
import Foundation
import QuartzCore

/// Consumes the hub's `AVCaptureVideoDataOutput` instead of `AVCaptureMovieFileOutput`.
/// Movie-file output can only change files by stopping capture; rolling AVAssetWriters let
/// the camera device and capture session stay warm while only the durable output changes.
public final class CameraTrackRecorderLive: NSObject, TrackRecorder, @unchecked Sendable {
    private static let firstSampleTimeout = 5.0
    private static let stopFinalizationTimeout = 5.0

    private final class WriterChunk: @unchecked Sendable {
        let outputURL: URL
        let sequence: Int
        let writer: AVAssetWriter
        let input: AVAssetWriterInput
        var normalizedStartPTS: CMTime?
        var timelineStartPTS: CMTime?
        var lastNormalizedPTS: CMTime?

        init(outputURL: URL, sequence: Int, writer: AVAssetWriter, input: AVAssetWriterInput) {
            self.outputURL = outputURL
            self.sequence = sequence
            self.writer = writer
            self.input = input
        }
    }

    private struct State {
        var startedAtHostTime: Double?
        var isPaused = false
        var needsResumeRebase = false
        var lastRawPTS: CMTime?
        /// The final written frame's duration.  Pause rebasing preserves this normal
        /// frame interval instead of making the first resumed frame share the previous
        /// frame's timestamp (which can make AVAssetWriter drop it).
        var lastRawSampleDuration: CMTime?
        var pauseOffset = CMTime.zero
        var recordingWarning: String?
        var firstSampleContinuation: CheckedContinuation<Void, Error>?
        var stopping = false
    }

    private let deviceID: String?
    private let logicalTrack: RecordingTrack
    private let healthTrack: CaptureTrack
    private let sampleQueue = DispatchQueue(label: "recorder.camera.rollingWriter")
    private let stateLock = NSLock()
    private let reporterLock = NSLock()
    private let healthReporterLock = NSLock()
    private let finalizationGroup = DispatchGroup()
    private var state = State()
    private var chunkReporter: (@Sendable (TrackChunk) -> Void)?
    private var healthReporter: (@Sendable (CaptureHealthEvent) -> Void)?
    private var activeChunk: WriterChunk?
    private var outputURL: URL?
    private var timelineOriginPTS: CMTime?
    private var nextSequence = 0

    @MainActor
    public var captureSession: AVCaptureSession? { CameraSessionHubLive.shared.captureSession }

    public var previewAttachment: ((AVCaptureSession) -> Void)?
    public var previewFrameHandler: ((CVPixelBuffer) -> Void)?

    public init(deviceID: String? = nil, logicalTrack: RecordingTrack = .camera,
                healthTrack: CaptureTrack = .camera) {
        self.deviceID = deviceID
        self.logicalTrack = logicalTrack
        self.healthTrack = healthTrack
    }

    public var startedAtHostTime: Double? {
        stateLock.lock(); defer { stateLock.unlock() }
        return state.startedAtHostTime
    }

    public var recordingWarning: String? {
        stateLock.lock(); defer { stateLock.unlock() }
        return state.recordingWarning
    }

    public func setChunkReporter(_ reporter: @escaping @Sendable (TrackChunk) -> Void) {
        reporterLock.lock(); chunkReporter = reporter; reporterLock.unlock()
    }

    public func setHealthReporter(_ reporter: @escaping @Sendable (CaptureHealthEvent) -> Void) {
        healthReporterLock.lock(); healthReporter = reporter; healthReporterLock.unlock()
    }

    public func start(outputURL: URL) async throws {
        try? FileManager.default.removeItem(at: outputURL)
        self.outputURL = outputURL
        resetForStart()
        do {
            guard let session = await CameraSessionHubLive.shared.ensureRunning(deviceID: deviceID) else {
                throw RecordingError.deviceUnavailable("камера: не удалось открыть устройство")
            }
            await attachPreviewIfNeeded(session: session)
            await MainActor.run {
                CameraSessionHubLive.shared.frameHandler = { [weak self] pixelBuffer in
                    self?.previewFrameHandler?(pixelBuffer)
                }
                CameraSessionHubLive.shared.sampleBufferHandler = { [weak self] sampleBuffer in
                    // Health describes the capture source, not how quickly a rolling
                    // AVAssetWriter happens to finish its previous chunk. `rotate()` may
                    // briefly occupy `sampleQueue` while `finishWriting` completes; when
                    // the heartbeat lived in `consume` that perfectly healthy delay was
                    // misreported as a dead camera even though the hub and preview kept
                    // receiving frames. Report at the AVCapture callback boundary and
                    // keep writer failures as their own `.failed` events.
                    self?.reportHealth(.sample(
                        self?.healthTrack ?? .camera,
                        bytes: Int64(max(0, CMSampleBufferGetTotalSampleSize(sampleBuffer)))
                    ))
                    let boxedSample = UncheckedSendableBox(sampleBuffer)
                    self?.sampleQueue.async { [weak self] in self?.consume(boxedSample.value) }
                }
                // Nothing below this point mutates the graph. Rotating a chunk therefore
                // cannot renegotiate or interrupt the selected camera device.
                CameraSessionHubLive.shared.lockGraphForRecording()
            }
            reportHealth(.connected(healthTrack, true))
            try await waitForFirstSample()
        } catch {
            reportHealth(.failed(healthTrack, message: error.localizedDescription))
            await cleanUpAfterStartFailure()
            throw error as? RecordingError ?? RecordingError.deviceUnavailable("камера: \(error)")
        }
    }

    public func pause() async {
        pauseSynchronously()
    }

    private func pauseSynchronously() {
        stateLock.lock()
        guard !state.stopping, !state.isPaused else { stateLock.unlock(); return }
        state.isPaused = true
        stateLock.unlock()
    }

    public func resume() async {
        resumeSynchronously()
    }

    private func resumeSynchronously() {
        stateLock.lock()
        guard !state.stopping, state.isPaused else { stateLock.unlock(); return }
        state.isPaused = false
        // First post-resume sample removes the native source-time hole, excluding a pause
        // from the project session timeline without relying on wall-clock jitter.
        state.needsResumeRebase = true
        stateLock.unlock()
    }

    public func stop() async throws {
        await MainActor.run {
            CameraSessionHubLive.shared.sampleBufferHandler = nil
            CameraSessionHubLive.shared.frameHandler = nil
        }
        // This drain includes every callback enqueued before detaching the hub handler.
        sampleQueue.sync { [weak self] in self?.finishActiveWriter() }
        do {
            try await withStopStageTimeout(seconds: Self.stopFinalizationTimeout) { [finalizationGroup] in
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    finalizationGroup.notify(queue: .global()) { continuation.resume() }
                }
            }
        } catch {
            await releaseCameraSession()
            throw error
        }
        await releaseCameraSession()
        // `recordingWarning` is intentionally non-fatal: the session aggregates it into a
        // partial-but-usable outcome after all tracks have stopped. Only an actual stop or
        // finalization timeout above throws from this method.
    }

    private func resetForStart() {
        sampleQueue.sync {
            activeChunk = nil
            timelineOriginPTS = nil
            nextSequence = 0
        }
        stateLock.lock(); state = State(); stateLock.unlock()
    }

    private func attachPreviewIfNeeded(session: AVCaptureSession) async {
        guard let previewAttachment else { return }
        await MainActor.run { previewAttachment(session) }
        try? await Task.sleep(nanoseconds: 100_000_000)
    }

    private func waitForFirstSample() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            stateLock.lock()
            if state.startedAtHostTime != nil {
                stateLock.unlock()
                continuation.resume()
                return
            }
            state.firstSampleContinuation = continuation
            stateLock.unlock()
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(Self.firstSampleTimeout * 1_000_000_000))
                self?.resumeFirstSample(with: .failure(
                    RecordingError.deviceUnavailable("камера: нет видеокадров")
                ))
            }
        }
    }

    private func resumeFirstSample(with result: Result<Void, Error>) {
        stateLock.lock()
        let continuation = state.firstSampleContinuation
        state.firstSampleContinuation = nil
        stateLock.unlock()
        switch result {
        case .success: continuation?.resume()
        case .failure(let error): continuation?.resume(throwing: error)
        }
    }

    private func consume(_ sampleBuffer: CMSampleBuffer) {
        guard sampleBuffer.isValid else { reportHealth(.dropped(healthTrack, count: 1)); return }
        let rawPTS = sampleBuffer.presentationTimeStamp
        guard rawPTS.isValid else { reportHealth(.dropped(healthTrack, count: 1)); return }
        stateLock.lock()
        if state.stopping || state.isPaused { stateLock.unlock(); return }
        if state.needsResumeRebase {
            if let lastRawPTS = state.lastRawPTS {
                state.pauseOffset = cameraPauseRebasedOffset(existingOffset: state.pauseOffset,
                                                             lastRawPTS: lastRawPTS,
                                                             lastSampleDuration: state.lastRawSampleDuration,
                                                             resumedRawPTS: rawPTS)
            }
            state.needsResumeRebase = false
        }
        let normalizedPTS = CMTimeSubtract(rawPTS, state.pauseOffset)
        stateLock.unlock()
        guard normalizedPTS.isValid else { reportHealth(.dropped(healthTrack, count: 1)); return }

        do {
            if let activeChunk,
               CameraChunkRotationPolicy.shouldRotate(chunkStartPTS: activeChunk.normalizedStartPTS,
                                                       incomingPTS: normalizedPTS) {
                rotate(before: sampleBuffer, normalizedPTS: normalizedPTS)
                return
            }
            let chunk = try activeChunk ?? makeAndStartChunk(for: sampleBuffer, normalizedPTS: normalizedPTS)
            append(sampleBuffer, rawPTS: rawPTS, normalizedPTS: normalizedPTS, to: chunk)
        } catch {
            recordFailure(error.localizedDescription)
            resumeFirstSample(with: .failure(error))
        }
    }

    private func append(_ sampleBuffer: CMSampleBuffer, rawPTS: CMTime, normalizedPTS: CMTime,
                        to chunk: WriterChunk) {
        guard chunk.input.isReadyForMoreMediaData,
              let rebased = shifted(sampleBuffer, by: chunk.normalizedStartPTS ?? normalizedPTS) else {
            reportHealth(.dropped(healthTrack, count: 1))
            return
        }
        guard chunk.input.append(rebased) else {
            let message = chunk.writer.error?.localizedDescription ?? "camera append failed"
            recordFailure(message)
            reportHealth(.failed(healthTrack, message: message))
            return
        }
        chunk.lastNormalizedPTS = normalizedPTS
        stateLock.lock()
        state.lastRawPTS = rawPTS
        state.lastRawSampleDuration = sampleBuffer.duration
        if state.startedAtHostTime == nil { state.startedAtHostTime = CACurrentMediaTime() }
        stateLock.unlock()
        resumeFirstSample(with: .success(()))
    }

    private func makeAndStartChunk(for sampleBuffer: CMSampleBuffer, normalizedPTS: CMTime) throws -> WriterChunk {
        guard let baseURL = outputURL else { throw RecordingError.writerFailed("camera output missing") }
        let sequence = nextSequence
        nextSequence += 1
        let url = chunkURL(base: baseURL, sequence: sequence)
        try? FileManager.default.removeItem(at: url)
        let format = CMSampleBufferGetFormatDescription(sampleBuffer)
        let size = format.map(CMVideoFormatDescriptionGetDimensions) ?? CMVideoDimensions(width: 1280, height: 720)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        // Noisy webcam footage is substantially harder to compress than a desktop. The
        // previous ~4.6 Mbps at 720p visibly smeared hair/skin in low light; use roughly
        // twice the bits-per-pixel budget and H.264 High profile.
        let bitrate = max(8_000_000, min(32_000_000, Int(size.width * size.height) * 10))
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoExpectedSourceFrameRateKey: 30,
                AVVideoMaxKeyFrameIntervalKey: 60
            ]
        ])
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { throw RecordingError.writerFailed("cannot add camera chunk input") }
        writer.add(input)
        guard writer.startWriting() else {
            throw RecordingError.writerFailed(writer.error?.localizedDescription ?? "camera startWriting failed")
        }
        writer.startSession(atSourceTime: .zero)
        let chunk = WriterChunk(outputURL: url, sequence: sequence, writer: writer, input: input)
        chunk.normalizedStartPTS = normalizedPTS
        if timelineOriginPTS == nil { timelineOriginPTS = normalizedPTS }
        chunk.timelineStartPTS = CMTimeSubtract(normalizedPTS, timelineOriginPTS ?? normalizedPTS)
        activeChunk = chunk
        report(TrackChunk(track: logicalTrack, file: url.lastPathComponent, sequence: sequence,
                          lifecycle: .open, sessionStartSeconds: seconds(chunk.timelineStartPTS)))
        return chunk
    }

    private func rotate(before sampleBuffer: CMSampleBuffer, normalizedPTS: CMTime) {
        guard let outgoing = activeChunk else { return }
        do {
            activeChunk = nil
            let next = try makeAndStartChunk(for: sampleBuffer, normalizedPTS: normalizedPTS)
            append(sampleBuffer, rawPTS: sampleBuffer.presentationTimeStamp, normalizedPTS: normalizedPTS, to: next)
            seal(outgoing, endNormalizedPTS: outgoing.lastNormalizedPTS)
        } catch {
            activeChunk = outgoing
            recordFailure("camera rotation failed: \(error.localizedDescription)")
        }
    }

    private func finishActiveWriter() {
        stateLock.lock(); state.stopping = true; stateLock.unlock()
        guard let activeChunk else { return }
        self.activeChunk = nil
        seal(activeChunk, endNormalizedPTS: activeChunk.lastNormalizedPTS)
    }

    private func seal(_ chunk: WriterChunk, endNormalizedPTS: CMTime?) {
        chunk.input.markAsFinished()
        let start = seconds(chunk.timelineStartPTS)
        let end = endNormalizedPTS.flatMap { value -> Double? in
            guard let origin = timelineOriginPTS else { return nil }
            return max(start ?? 0, CMTimeGetSeconds(CMTimeSubtract(value, origin)))
        }
        let reporter = currentReporter()
        finalizationGroup.enter()
        chunk.writer.finishWriting { [finalizationGroup] in
            let succeeded = chunk.writer.status == .completed
            let bytes = (try? FileManager.default.attributesOfItem(atPath: chunk.outputURL.path)[.size]) as? Int64
            reporter?(TrackChunk(track: self.logicalTrack, file: chunk.outputURL.lastPathComponent, sequence: chunk.sequence,
                                  lifecycle: succeeded ? .finalized : .failed,
                                  sessionStartSeconds: start, sessionEndSeconds: end, byteCount: bytes))
            if !succeeded {
                let message = chunk.writer.error?.localizedDescription ?? "camera chunk finalization failed"
                self.recordFailure(message)
                self.reportHealth(.failed(self.healthTrack, message: message))
            }
            finalizationGroup.leave()
        }
    }

    private func cleanUpAfterStartFailure() async {
        await MainActor.run {
            CameraSessionHubLive.shared.sampleBufferHandler = nil
            CameraSessionHubLive.shared.frameHandler = nil
        }
        sampleQueue.sync { [weak self] in self?.finishActiveWriter() }
        await releaseCameraSession()
    }

    private func releaseCameraSession() async {
        await MainActor.run { CameraSessionHubLive.shared.unlockGraphForRecording() }
        await CameraSessionHubLive.shared.stop()
        reportHealth(.connected(healthTrack, false))
    }

    private func currentReporter() -> (@Sendable (TrackChunk) -> Void)? {
        reporterLock.lock(); defer { reporterLock.unlock() }
        return chunkReporter
    }
    private func report(_ chunk: TrackChunk) { currentReporter()?(chunk) }
    private func currentHealthReporter() -> (@Sendable (CaptureHealthEvent) -> Void)? {
        healthReporterLock.lock(); defer { healthReporterLock.unlock() }
        return healthReporter
    }
    private func reportHealth(_ event: CaptureHealthEvent) { currentHealthReporter()?(event) }
    private func recordFailure(_ message: String) {
        stateLock.lock()
        if state.recordingWarning == nil { state.recordingWarning = message }
        stateLock.unlock()
    }
    private func chunkURL(base: URL, sequence: Int) -> URL {
        guard sequence > 0 else { return base }
        let stem = base.deletingPathExtension().lastPathComponent
        return base.deletingLastPathComponent().appendingPathComponent(
            "\(stem)-chunk-\(String(format: "%04d", sequence)).\(base.pathExtension)"
        )
    }
    private func seconds(_ time: CMTime?) -> Double? {
        guard let time, time.isValid else { return nil }
        let value = CMTimeGetSeconds(time)
        return value.isFinite ? value : nil
    }
}

enum CameraChunkRotationPolicy {
    static let targetDurationSeconds = 5.0
    static func shouldRotate(chunkStartPTS: CMTime?, incomingPTS: CMTime,
                             targetDurationSeconds: Double = targetDurationSeconds) -> Bool {
        guard let chunkStartPTS, incomingPTS.isValid, chunkStartPTS.isValid else { return false }
        return CMTimeGetSeconds(CMTimeSubtract(incomingPTS, chunkStartPTS)) >= targetDurationSeconds
    }
}

/// Removes only paused source time.  The natural interval after the final pre-pause frame
/// remains in the stream so the first resumed frame is strictly later, not a duplicate PTS.
func cameraPauseRebasedOffset(existingOffset: CMTime, lastRawPTS: CMTime,
                              lastSampleDuration: CMTime?, resumedRawPTS: CMTime) -> CMTime {
    guard lastRawPTS.isValid, resumedRawPTS.isValid else { return existingOffset }
    let naturalInterval = lastSampleDuration
        .flatMap { $0.isValid && CMTimeCompare($0, .zero) > 0 ? $0 : nil } ?? .zero
    let elapsed = CMTimeSubtract(resumedRawPTS, lastRawPTS)
    let candidateGap = CMTimeSubtract(elapsed, naturalInterval)
    let pausedGap = CMTimeCompare(candidateGap, .zero) > 0 ? candidateGap : .zero
    return CMTimeAdd(existingOffset, pausedGap)
}

private func shifted(_ sampleBuffer: CMSampleBuffer, by offset: CMTime) -> CMSampleBuffer? {
    var timing = CMSampleTimingInfo()
    guard CMSampleBufferGetSampleTimingInfo(sampleBuffer, at: 0, timingInfoOut: &timing) == noErr else { return nil }
    timing.presentationTimeStamp = CMTimeSubtract(timing.presentationTimeStamp, offset)
    if timing.decodeTimeStamp.isValid { timing.decodeTimeStamp = CMTimeSubtract(timing.decodeTimeStamp, offset) }
    var result: CMSampleBuffer?
    guard CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: sampleBuffer,
                                                sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                                sampleBufferOut: &result) == noErr else { return nil }
    return result
}

// Compatibility for existing pure restart-policy tests. Rolling writers isolate failures to
// a sealed chunk and no longer restart the whole camera output.
enum CameraRestartDecision: Equatable { case attempt(number: Int); case giveUp }
enum CameraRestartPolicy {
    static let maximumAttempts = 1
    static func decide(attemptsSoFar: Int) -> CameraRestartDecision {
        attemptsSoFar < maximumAttempts ? .attempt(number: attemptsSoFar + 1) : .giveUp
    }
}
