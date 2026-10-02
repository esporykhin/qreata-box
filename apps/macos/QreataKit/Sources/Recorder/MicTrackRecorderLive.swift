import AVFoundation
import EditModel
import Foundation
import QuartzCore

/// A selected-device microphone capture with rolling AAC writers.  `AVAudioRecorder`
/// follows the system default input and cannot rotate safely; AVCapture gives us actual
/// sample timestamps, device selection, and one live capture session while `.m4a` writers
/// are independently finalized every five seconds.
public final class MicTrackRecorderLive: NSObject, TrackRecorder,
                                         AVCaptureAudioDataOutputSampleBufferDelegate,
                                         @unchecked Sendable {
    private static let firstSampleTimeout = 5.0
    private static let stopFinalizationTimeout = 5.0

    private final class WriterChunk: @unchecked Sendable {
        let outputURL: URL
        let sequence: Int
        let writer: AVAssetWriter
        let input: AVAssetWriterInput
        var normalizedStartPTS: CMTime?
        var timelineStartPTS: CMTime?
        var lastNormalizedEndPTS: CMTime?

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
        var pauseOffset = CMTime.zero
        var recordingWarning: String?
        var firstSampleContinuation: CheckedContinuation<Void, Error>?
        var stopping = false
    }

    private let deviceID: String?
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "recorder.microphone.session")
    private let outputQueue = DispatchQueue(label: "recorder.microphone.rollingWriter", qos: .userInitiated)
    private let audioOutput = AVCaptureAudioDataOutput()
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

    /// Metering/UI code may subscribe to timed native audio samples without coupling the
    /// recorder to a particular meter implementation.  The callback runs on `outputQueue`.
    public var meterSampleHandler: ((CMSampleBuffer) -> Void)?

    public init(deviceID: String? = nil) { self.deviceID = deviceID }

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
            try await authorizeIfNeeded()
            try await configureAndStartSession()
            reportHealth(.connected(.microphone, true))
            try await waitForFirstSample()
        } catch {
            reportHealth(.failed(.microphone, message: error.localizedDescription))
            await cleanUpAfterStartFailure()
            throw error as? RecordingError ?? RecordingError.deviceUnavailable("микрофон: \(error)")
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
        state.needsResumeRebase = true
        stateLock.unlock()
    }

    public func stop() async throws {
        await stopSession()
        // `stopRunning()` prevents new device samples; the sync drains every already
        // delivered callback before publishing the last sealed chunk.
        outputQueue.sync { [weak self] in self?.finishActiveWriter() }
        do {
            try await withStopStageTimeout(seconds: Self.stopFinalizationTimeout) { [finalizationGroup] in
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    finalizationGroup.notify(queue: .global()) { continuation.resume() }
                }
            }
        } catch {
            throw error
        }
        // The orchestrator turns this non-fatal warning into a partial result. A usable
        // sealed microphone take must still reach the editor when another chunk degraded.
    }

    public func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                              from connection: AVCaptureConnection) {
        consume(sampleBuffer)
    }

    private func resetForStart() {
        outputQueue.sync {
            activeChunk = nil
            timelineOriginPTS = nil
            nextSequence = 0
        }
        stateLock.lock(); state = State(); stateLock.unlock()
    }

    private func authorizeIfNeeded() async throws {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .audio) else {
                throw RecordingError.permissionDenied("mic")
            }
        case .denied, .restricted:
            throw RecordingError.permissionDenied("mic")
        @unknown default:
            throw RecordingError.permissionDenied("mic")
        }
    }

    private func configureAndStartSession() async throws {
        let selectedID = deviceID
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            sessionQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: RecordingError.deviceUnavailable("микрофон"))
                    return
                }
                guard let device = CaptureDeviceSelectionPolicy.resolve(
                    requestedID: selectedID,
                    lookup: { AVCaptureDevice(uniqueID: $0) },
                    defaultDevice: { AVCaptureDevice.default(for: .audio) }
                ) else {
                    continuation.resume(throwing: RecordingError.deviceUnavailable("микрофон: устройство не найдено"))
                    return
                }
                do {
                    let input = try AVCaptureDeviceInput(device: device)
                    self.session.beginConfiguration()
                    for input in self.session.inputs { self.session.removeInput(input) }
                    for output in self.session.outputs { self.session.removeOutput(output) }
                    guard self.session.canAddInput(input), self.session.canAddOutput(self.audioOutput) else {
                        self.session.commitConfiguration()
                        continuation.resume(throwing: RecordingError.deviceUnavailable("микрофон: нельзя открыть устройство"))
                        return
                    }
                    self.session.addInput(input)
                    self.audioOutput.setSampleBufferDelegate(self, queue: self.outputQueue)
                    self.session.addOutput(self.audioOutput)
                    self.session.commitConfiguration()
                    self.session.startRunning()
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func stopSession() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async { [weak self] in
                guard let self else { continuation.resume(); return }
                self.audioOutput.setSampleBufferDelegate(nil, queue: nil)
                if self.session.isRunning { self.session.stopRunning() }
                self.session.beginConfiguration()
                for input in self.session.inputs { self.session.removeInput(input) }
                for output in self.session.outputs { self.session.removeOutput(output) }
                self.session.commitConfiguration()
                continuation.resume()
            }
        }
        reportHealth(.connected(.microphone, false))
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
                    RecordingError.deviceUnavailable("микрофон: нет аудиосигнала")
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
        guard sampleBuffer.isValid else { reportHealth(.dropped(.microphone, count: 1)); return }
        meterSampleHandler?(sampleBuffer)
        let rawPTS = sampleBuffer.presentationTimeStamp
        guard rawPTS.isValid else { reportHealth(.dropped(.microphone, count: 1)); return }
        stateLock.lock()
        if state.stopping || state.isPaused { stateLock.unlock(); return }
        if state.needsResumeRebase {
            if let lastRawPTS = state.lastRawPTS {
                state.pauseOffset = CMTimeAdd(state.pauseOffset, CMTimeSubtract(rawPTS, lastRawPTS))
            }
            state.needsResumeRebase = false
        }
        let normalizedPTS = CMTimeSubtract(rawPTS, state.pauseOffset)
        stateLock.unlock()
        guard normalizedPTS.isValid else { reportHealth(.dropped(.microphone, count: 1)); return }

        reportHealth(.sample(.microphone, bytes: Int64(max(0, CMSampleBufferGetTotalSampleSize(sampleBuffer)))))
        reportHealth(.audioLevel(.microphone, CaptureHealthAudioLevel.peak(sampleBuffer: sampleBuffer)))

        do {
            if let activeChunk,
               MicChunkRotationPolicy.shouldRotate(chunkStartPTS: activeChunk.normalizedStartPTS,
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
              let rebased = shiftedMicrophoneSample(sampleBuffer, by: chunk.normalizedStartPTS ?? normalizedPTS) else {
            reportHealth(.dropped(.microphone, count: 1))
            return
        }
        guard chunk.input.append(rebased) else {
            let message = chunk.writer.error?.localizedDescription ?? "microphone append failed"
            recordFailure(message)
            reportHealth(.failed(.microphone, message: message))
            return
        }
        let sourceDuration = sampleBuffer.duration.isValid ? sampleBuffer.duration : .zero
        chunk.lastNormalizedEndPTS = CMTimeAdd(normalizedPTS, sourceDuration)
        stateLock.lock()
        state.lastRawPTS = rawPTS
        if state.startedAtHostTime == nil { state.startedAtHostTime = CACurrentMediaTime() }
        stateLock.unlock()
        resumeFirstSample(with: .success(()))
    }

    private func makeAndStartChunk(for sampleBuffer: CMSampleBuffer, normalizedPTS: CMTime) throws -> WriterChunk {
        guard let baseURL = outputURL else { throw RecordingError.writerFailed("microphone output missing") }
        let sequence = nextSequence
        nextSequence += 1
        let url = chunkURL(base: baseURL, sequence: sequence)
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
        let sourceFormat = CMSampleBufferGetFormatDescription(sampleBuffer)
        let channelCount = sourceFormat.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame }
            .map(Int.init) ?? 1
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: max(1, channelCount),
            AVEncoderBitRateKey: RecordingConfiguration.audioBitrate
        ], sourceFormatHint: sourceFormat)
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { throw RecordingError.writerFailed("cannot add microphone chunk input") }
        writer.add(input)
        guard writer.startWriting() else {
            throw RecordingError.writerFailed(writer.error?.localizedDescription ?? "microphone startWriting failed")
        }
        writer.startSession(atSourceTime: .zero)
        let chunk = WriterChunk(outputURL: url, sequence: sequence, writer: writer, input: input)
        chunk.normalizedStartPTS = normalizedPTS
        if timelineOriginPTS == nil { timelineOriginPTS = normalizedPTS }
        chunk.timelineStartPTS = CMTimeSubtract(normalizedPTS, timelineOriginPTS ?? normalizedPTS)
        activeChunk = chunk
        report(TrackChunk(track: .microphone, file: url.lastPathComponent, sequence: sequence,
                          lifecycle: .open, sessionStartSeconds: seconds(chunk.timelineStartPTS)))
        return chunk
    }

    private func rotate(before sampleBuffer: CMSampleBuffer, normalizedPTS: CMTime) {
        guard let outgoing = activeChunk else { return }
        do {
            activeChunk = nil
            let next = try makeAndStartChunk(for: sampleBuffer, normalizedPTS: normalizedPTS)
            append(sampleBuffer, rawPTS: sampleBuffer.presentationTimeStamp, normalizedPTS: normalizedPTS, to: next)
            seal(outgoing, endNormalizedPTS: outgoing.lastNormalizedEndPTS)
        } catch {
            activeChunk = outgoing
            recordFailure("microphone rotation failed: \(error.localizedDescription)")
        }
    }

    private func finishActiveWriter() {
        stateLock.lock(); state.stopping = true; stateLock.unlock()
        guard let activeChunk else { return }
        self.activeChunk = nil
        seal(activeChunk, endNormalizedPTS: activeChunk.lastNormalizedEndPTS)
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
            reporter?(TrackChunk(track: .microphone, file: chunk.outputURL.lastPathComponent, sequence: chunk.sequence,
                                  lifecycle: succeeded ? .finalized : .failed,
                                  sessionStartSeconds: start, sessionEndSeconds: end, byteCount: bytes))
            if !succeeded {
                let message = chunk.writer.error?.localizedDescription ?? "microphone chunk finalization failed"
                self.recordFailure(message)
                self.reportHealth(.failed(.microphone, message: message))
            }
            finalizationGroup.leave()
        }
    }

    private func cleanUpAfterStartFailure() async {
        await stopSession()
        outputQueue.sync { [weak self] in self?.finishActiveWriter() }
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

enum MicChunkRotationPolicy {
    static let targetDurationSeconds = 5.0
    static func shouldRotate(chunkStartPTS: CMTime?, incomingPTS: CMTime,
                             targetDurationSeconds: Double = targetDurationSeconds) -> Bool {
        guard let chunkStartPTS, incomingPTS.isValid, chunkStartPTS.isValid else { return false }
        return CMTimeGetSeconds(CMTimeSubtract(incomingPTS, chunkStartPTS)) >= targetDurationSeconds
    }
}

private func shiftedMicrophoneSample(_ sampleBuffer: CMSampleBuffer, by offset: CMTime) -> CMSampleBuffer? {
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
