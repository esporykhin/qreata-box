import Foundation
import ScreenCaptureKit
import AVFoundation
import QuartzCore

/// Records the main display (video + system audio) to an `.mp4` via ScreenCaptureKit
/// and `AVAssetWriter`. Thin IO wrapper — semantics only, exercised by the smoke CLI.
public final class ScreenTrackRecorderLive: NSObject, TrackRecorder, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let display: DisplayInfo
    private let configuration: RecordingConfiguration
    private let dimensions: Dimensions
    private let outputQueue = DispatchQueue(label: "recorder.screen.output")

    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var sessionStarted = false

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

    public func start(outputURL: URL) async throws {
        // The session owns the target path; a stale file from a prior failed/aborted
        // attempt must not make AVAssetWriter's construction fail.
        try? FileManager.default.removeItem(at: outputURL)

        do {
            try setUpWriter(outputURL: outputURL)
            try await setUpStream()
        } catch {
            cleanUpAfterStartFailure(outputURL: outputURL)
            throw error as? RecordingError ?? mapStartError(error)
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
        let filter = SCContentFilter(display: scDisplay, excludingWindows: try await ownWindows())
        let streamConfiguration = makeStreamConfiguration()
        let stream = SCStream(filter: filter, configuration: streamConfiguration, delegate: self)
        self.stream = stream

        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: outputQueue)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: outputQueue)
        try await stream.startCapture()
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
        try? FileManager.default.removeItem(at: outputURL)
    }

    public func stop() async throws {
        if let stream {
            try? await stream.stopCapture()
        }
        stream = nil

        videoInput?.markAsFinished()
        audioInput?.markAsFinished()

        guard let writer else { return }
        await writer.finishWriting()
        if writer.status == .failed {
            throw RecordingError.writerFailed(writer.error?.localizedDescription ?? "finishWriting failed")
        }
        if let streamError {
            throw RecordingError.writerFailed("stream stopped: \(streamError.localizedDescription)")
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        stateLock.lock()
        _streamError = error
        stateLock.unlock()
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
            throw RecordingError.deviceUnavailable("display unavailable")
        }
        return match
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

private func mapStartError(_ error: Error) -> RecordingError {
    let nsError = error as NSError
    if nsError.domain == SCStreamError.errorDomain,
       let code = SCStreamError.Code(rawValue: nsError.code),
       code == .userDeclined {
        return .permissionDenied("screen")
    }
    return .deviceUnavailable(nsError.localizedDescription)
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
