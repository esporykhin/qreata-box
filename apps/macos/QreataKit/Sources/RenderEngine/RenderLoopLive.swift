import AVFoundation
import CoreImage
import EditModel
import MediaEffects
import Foundation
import SwiftUI
import Transcription

/// Errors thrown by the offline render loop. `RenderEngine` has no dependency on
/// `Recorder` (where `FileLog`/`RecordingError` live — see `AudioMixBuilderLive`'s
/// doc comment for why), so these are the module's own error type.
///
/// - Note: there is no `.readerFailed` case — a broken/missing `AVAssetReader` for a
///   segment is, per spec, "no content" for that segment (screen freezes on its last
///   frame, camera draws no bubble) rather than a fatal render error, so nothing in this
///   file ever needs to surface a reader failure as a thrown error.
public enum RenderError: Error, Equatable {
    case writerFailed(String)
}

/// Reads the screen/camera source tracks per `RenderPlan`, composites each output frame
/// with Core Image, and writes an H.264 `.mp4` (video-only — audio is muxed in later by
/// `Exporter`). Thin IO/compositing orchestrator; the geometry/plan math it consumes
/// (`RenderPlan`, `LayoutMath`, `BackgroundSpec`) is pure and tested elsewhere, so this
/// file (named with the `Live` suffix) is excluded from the coverage gate.
public enum RenderLoopLive {

    /// Renders `plan`'s frame schedule to `outputURL`, an `.mp4` containing only the
    /// composited video track. `screenURL`/`cameraURL` are the source files to read from
    /// (`cameraURL` is `nil` when the project has no camera track). `progress` is called
    /// with a fraction in `0...1`; `isCancelled` is polled once per frame — a `true`
    /// return cancels the writer, deletes any partial output, and throws
    /// `CancellationError`.
    public static func render(plan: RenderPlan,
                               state: EditState,
                               background: BackgroundSpec,
                               screenURL: URL,
                               cameraURL: URL?,
                               cursorTimeline: CursorTimeline = CursorTimeline(events: []),
                               transcript: Transcript? = nil,
                               outputURL: URL,
                               progress: @escaping (Double) -> Void,
                               isCancelled: @escaping () -> Bool) async throws {
        try await render(plan: plan, state: state, background: background,
                         screenAsset: AVURLAsset(url: screenURL),
                         cameraAsset: cameraURL.map { AVURLAsset(url: $0) },
                         cursorTimeline: cursorTimeline, transcript: transcript, outputURL: outputURL,
                         progress: progress, isCancelled: isCancelled)
    }

    /// Asset-based entry point used by the exporter for a session-positioned chunk
    /// composition.  Kept alongside the URL overload so existing callers and legacy
    /// projects retain their exact behavior.
    public static func render(plan: RenderPlan,
                               state: EditState,
                               background: BackgroundSpec,
                               screenAsset: AVAsset,
                               cameraAsset: AVAsset?,
                               cursorTimeline: CursorTimeline = CursorTimeline(events: []),
                               transcript: Transcript? = nil,
                               outputURL: URL,
                               progress: @escaping (Double) -> Void,
                               isCancelled: @escaping () -> Bool) async throws {
        try? FileManager.default.removeItem(at: outputURL)

        let writerContext = try makeWriterContext(plan: plan, outputURL: outputURL)
        let ciContext = makeCIContext()
        let backgroundImage = BackgroundImageLive.makeImage(spec: background, width: plan.width, height: plan.height)

        var screenCursor = SegmentFrameCursor(asset: screenAsset, ranges: plan.screenRanges)
        var cameraCursor = cameraAsset.map { SegmentFrameCursor(asset: $0, ranges: plan.cameraRanges) }
        var maskCache = MaskCache()
        var lastCaption: (key: String, image: CIImage)?
        let segmentation = state.cameraLayer?.background == nil ? nil
            : PersonSegmentationLive(quality: .fast, maxDownscaledDimension: 256,
                                     ciContext: ciContext)
        var cameraMask: CIImage?
        var lastCameraSourceTime: Double?
        var lastMaskOutputTime: Double?

        // Built once, outside the per-frame loop, and reused for every frame — the
        // arrow's PIXEL size (cursor-layer `size` × output-resolution scale) is constant
        // for the whole export, only its on-screen POSITION changes frame to frame.
        // `nil` whenever there's nothing to ever draw (disabled, or an empty timeline —
        // e.g. a project recorded before cursor tracking existed).
        let effectiveCursorLayer = CursorLayerLogic.effective(state.cursorLayer)
        let cursorArrowAsset: CursorOverlayRenderer.ArrowAsset? = {
            guard effectiveCursorLayer.enabled, !cursorTimeline.events.isEmpty else { return nil }
            let pixelSize = CGFloat(CursorArrow.baseHeight) * CGFloat(effectiveCursorLayer.size)
                * (CGFloat(plan.height) / 1080)
            return CursorOverlayRenderer.makeArrowAsset(size: pixelSize)
        }()

        let totalFrames = plan.frames.count
        let progressStep = max(1, totalFrames / 33) // ~every 3%
        let profile = ProcessInfo.processInfo.environment["QREATA_EXPORT_PROFILE"] == "1"
        var profileRead = 0.0
        var profileMask = 0.0
        var profileCompose = 0.0
        var profileAppend = 0.0

        do {
            for (index, frame) in plan.frames.enumerated() {
                if isCancelled() {
                    writerContext.writer.cancelWriting()
                    try? FileManager.default.removeItem(at: outputURL)
                    throw CancellationError()
                }

                // `frame.sourceTime` is a SESSION-time position; `screenRanges`/`cameraRanges`
                // (and therefore each `SegmentReader`'s PTS) are in that track's own FILE-time
                // space, shifted by `plan.leadIns` and clamped to `>= 0` (mirrors the clamp
                // `RenderPlan.readRanges` applies when building those ranges — see its doc
                // comment). Sampling with the raw session time here would read the wrong
                // frame (or run off the end of the reader) whenever a track's lead-in is
                // non-zero.
                let readStart = profile ? CFAbsoluteTimeGetCurrent() : 0
                let screenFileTime = max(0, frame.sourceTime + plan.leadIns.screen)
                let cameraFileTime = max(0, frame.sourceTime + plan.leadIns.camera)
                let screenPixelBuffer = await screenCursor.frame(atFileTime: screenFileTime)
                let cameraPixelBuffer = await cameraCursor?.frame(atFileTime: cameraFileTime)
                if profile { profileRead += CFAbsoluteTimeGetCurrent() - readStart }

                let layout = LayoutMath.frameLayout(atSource: frame.sourceTime, state: state,
                                                     outputWidth: plan.width, outputHeight: plan.height)

                let maskStart = profile ? CFAbsoluteTimeGetCurrent() : 0
                if let cameraPixelBuffer, layout.bubbleRect != nil, let segmentation {
                    let jumped = lastCameraSourceTime.map {
                        frame.sourceTime < $0 || frame.sourceTime - $0 > 0.5
                    } ?? true
                    let maskAge = lastMaskOutputTime.map { frame.outputTime - $0 } ?? .infinity
                    if jumped || maskAge >= 0.15 {
                        cameraMask = segmentation.mask(for: cameraPixelBuffer)
                        lastMaskOutputTime = frame.outputTime
                    }
                    lastCameraSourceTime = frame.sourceTime
                } else {
                    cameraMask = nil
                    lastCameraSourceTime = nil
                    lastMaskOutputTime = nil
                }
                if profile { profileMask += CFAbsoluteTimeGetCurrent() - maskStart }

                let composeStart = profile ? CFAbsoluteTimeGetCurrent() : 0
                var composed = FrameCompositor.compose(background: backgroundImage,
                                                         screenPixelBuffer: screenPixelBuffer,
                                                         privacyRegions: state.privacyRegions ?? [],
                                                         sourceTime: frame.sourceTime,
                                                         cameraPixelBuffer: cameraPixelBuffer,
                                                         cameraBackground: state.cameraLayer?.background,
                                                         cameraMask: cameraMask,
                                                         layout: layout,
                                                         primaryVideoFillsFrame: plan.primaryVideoFillsFrame,
                                                         maskCache: &maskCache,
                                                         outputWidth: plan.width,
                                                         outputHeight: plan.height)

                // After the camera bubble (per spec — the cursor overlays everything,
                // including the bubble, matching what actually recording the screen with
                // the system cursor visible would look like).
                if let cursorArrowAsset {
                    composed = CursorOverlayRenderer.compose(over: composed, timeline: cursorTimeline,
                                                              sourceTime: state.screenImageTime(at: frame.sourceTime, fps: plan.fps),
                                                              arrowAsset: cursorArrowAsset,
                                                              clickHighlight: effectiveCursorLayer.clickHighlight,
                                                              size: effectiveCursorLayer.size,
                                                              outputWidth: plan.width, outputHeight: plan.height, layout: layout,
                                                              cornerMask: layout.cornerRadius > 0 ? maskCache.cornerMask(forRect: CoordinateFlip.ciRect(layout.videoRect, inHeight: CGFloat(plan.height)), radius: layout.cornerRadius) : nil)
                }


                if state.captionsEnabled == true,
                   !state.hasMicrophoneEdit(at: frame.sourceTime),
                   let transcript,
                   let cue = CaptionCue.at(frame.sourceTime, in: transcript) {
                    let overlay: CIImage
                    if let lastCaption, lastCaption.key == cue.cacheKey {
                        overlay = lastCaption.image
                    } else {
                        overlay = CaptionRenderer.image(cue: cue, width: plan.width, height: plan.height)
                        lastCaption = (cue.cacheKey, overlay)
                    }
                    composed = overlay.composited(over: composed)
                }
                if profile { profileCompose += CFAbsoluteTimeGetCurrent() - composeStart }

                let appendStart = profile ? CFAbsoluteTimeGetCurrent() : 0
                try await appendFrame(composed, outputTime: frame.outputTime, context: writerContext, ciContext: ciContext)
                if profile { profileAppend += CFAbsoluteTimeGetCurrent() - appendStart }

                if index % progressStep == 0 || index == totalFrames - 1 {
                    progress(totalFrames > 0 ? Double(index + 1) / Double(totalFrames) : 1)
                }
            }
        } catch {
            if writerContext.writer.status == .writing {
                writerContext.writer.cancelWriting()
            }
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }

        if profile {
            fputs("QREATA_EXPORT_PROFILE frames=\(totalFrames) read=\(profileRead) mask=\(profileMask) compose=\(profileCompose) append=\(profileAppend)\n", stderr)
        }

        try await finish(writerContext)
    }

    // MARK: - Writer setup

    private struct WriterContext {
        let writer: AVAssetWriter
        let input: AVAssetWriterInput
        let adaptor: AVAssetWriterInputPixelBufferAdaptor
    }

    private static func makeWriterContext(plan: RenderPlan, outputURL: URL) throws -> WriterContext {
        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        } catch {
            throw RenderError.writerFailed(error.localizedDescription)
        }

        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: plan.width,
            AVVideoHeightKey: plan.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: plan.videoBitrate
            ]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false

        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: plan.width,
            kCVPixelBufferHeightKey as String: plan.height
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attributes)

        guard writer.canAdd(input) else {
            throw RenderError.writerFailed("cannot add video input")
        }
        writer.add(input)

        guard writer.startWriting() else {
            throw RenderError.writerFailed(writer.error?.localizedDescription ?? "startWriting failed")
        }
        writer.startSession(atSourceTime: .zero)

        return WriterContext(writer: writer, input: input, adaptor: adaptor)
    }

    private static func makeCIContext() -> CIContext {
        let options: [CIContextOption: Any] = [.cacheIntermediates: false,
                                               .priorityRequestLow: true]
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: options)
        }
        return CIContext(options: options)
    }

    private static func appendFrame(_ image: CIImage, outputTime: Double, context: WriterContext, ciContext: CIContext) async throws {
        // Do not allocate and render another full-resolution buffer while the encoder
        // still owns its previous buffers. On a long export this is the backpressure
        // boundary that keeps live memory bounded.
        try await waitUntilReady(context)
        guard let pool = context.adaptor.pixelBufferPool else {
            throw RenderError.writerFailed("no pixel buffer pool")
        }
        var pixelBufferOut: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBufferOut)
        guard status == kCVReturnSuccess, let pixelBuffer = pixelBufferOut else {
            throw RenderError.writerFailed("could not allocate pixel buffer")
        }
        ciContext.render(image, to: pixelBuffer)
        try await waitUntilReady(context)

        let pts = CMTime(seconds: outputTime, preferredTimescale: 600)
        guard context.adaptor.append(pixelBuffer, withPresentationTime: pts) else {
            throw RenderError.writerFailed(context.writer.error?.localizedDescription ?? "append failed")
        }
    }

    private static func waitUntilReady(_ context: WriterContext) async throws {
        while !context.input.isReadyForMoreMediaData {
            try Task.checkCancellation()
            guard context.writer.status == .writing else {
                throw RenderError.writerFailed(context.writer.error?.localizedDescription ?? "video writer stopped")
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private static func finish(_ context: WriterContext) async throws {
        context.input.markAsFinished()
        await context.writer.finishWriting()

        if context.writer.status == .failed {
            throw RenderError.writerFailed(context.writer.error?.localizedDescription ?? "finishWriting failed")
        }
    }
}

// MARK: - Segment frame cursor

/// Walks a track's `SegmentReadRange`s (in file-time order) and, for each requested
/// source time, returns the most recent sample whose PTS is `<= t` (holding one buffer
/// "ahead" as the reader delivers samples). When a track has never produced a frame
/// (empty ranges, or the reader failed to produce anything) this yields `nil` — the
/// caller treats that as "no content" (background-only for screen, no bubble for
/// camera). Once at least one frame has been read, a track that has run out of samples
/// for the current segment simply keeps returning its last frame (freeze), matching the
/// screen-track "hold last frame" behavior specified in the brief.
private struct SegmentFrameCursor {
    private var readers: [SegmentReader?]
    private var readerIndex = 0
    private var lastPixelBuffer: CVPixelBuffer?
    private var pendingPixelBuffer: CVPixelBuffer?
    private var pendingPTS: Double?

    init(asset: AVAsset, ranges: [SegmentReadRange]) {
        self.readers = ranges.compactMap { range -> SegmentReader? in
            range.fileEnd > range.fileStart ? SegmentReader(asset: asset, range: range) : nil
        }.map(Optional.some)
    }

    mutating func frame(atFileTime t: Double) async -> CVPixelBuffer? {
        await advanceUntilCaughtUp(to: t)
        return lastPixelBuffer
    }

    private mutating func advanceUntilCaughtUp(to t: Double) async {
        while true {
            if pendingPixelBuffer == nil {
                await pullNext()
            }
            guard let pendingPTS, let pendingPixelBuffer else {
                return // exhausted all readers — freeze on lastPixelBuffer (possibly nil)
            }
            guard pendingPTS <= t else {
                return // next sample is still in the future; keep current lastPixelBuffer
            }
            lastPixelBuffer = pendingPixelBuffer
            self.pendingPixelBuffer = nil
            self.pendingPTS = nil
        }
    }

    private mutating func pullNext() async {
        while readerIndex < readers.count {
            if let (pts, buffer) = await readers[readerIndex]?.next() {
                pendingPTS = pts
                pendingPixelBuffer = buffer
                return
            }
            // Release the finished reader and its decoder immediately. A recording
            // with many cuts otherwise retains every previous decoding session until
            // the entire export completes.
            readers[readerIndex] = nil
            readerIndex += 1
        }
    }
}

/// Reads BGRA pixel buffers from one segment's `timeRange` of a source track file.
private final class SegmentReader {
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?
    private var started = false

    init(asset: AVAsset, range: SegmentReadRange) {
        self.asset = asset
        self.range = range
    }

    private let asset: AVAsset
    private let range: SegmentReadRange

    deinit { reader?.cancelReading() }

    /// Returns the next `(presentationTimeSeconds, pixelBuffer)` pair, or `nil` once this
    /// segment's reader is exhausted or could not be set up (missing/invalid video track —
    /// treated as "no content" for this segment rather than a fatal render error).
    func next() async -> (Double, CVPixelBuffer)? {
        if !started {
            started = true
            await setUp()
        }
        guard let output else { return nil }
        // An async render loop can stay on the same worker for thousands of frames.
        // Drain AVFoundation's autoreleased sample objects on every read so the
        // decoder's IOSurfaces do not accumulate until the whole export finishes.
        return autoreleasepool {
            guard let sampleBuffer = output.copyNextSampleBuffer(),
                  let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                return nil
            }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
            return (pts, imageBuffer)
        }
    }

    private func setUp() async {
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else { return }

        guard let assetReader = try? AVAssetReader(asset: asset) else { return }
        let settings: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        let trackOutput = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        // Keep the frame handed to Core Image independent of the decoder's XPC
        // surface pool. With zero-copy buffers, long exports can retain gigabytes
        // in VTDecoderXPCService even while Qreata's own RSS looks small.
        trackOutput.alwaysCopiesSampleData = true
        guard assetReader.canAdd(trackOutput) else { return }
        assetReader.add(trackOutput)

        let start = CMTime(seconds: range.fileStart, preferredTimescale: 600)
        let end = CMTime(seconds: range.fileEnd, preferredTimescale: 600)
        assetReader.timeRange = CMTimeRange(start: start, end: end)

        guard assetReader.startReading() else { return }
        self.reader = assetReader
        self.output = trackOutput
    }
}

// MARK: - Compositing

/// Caches the rounded-rect corner mask and the three camera-bubble shape masks so they're
/// generated (via `CGContext`) once and reused across every frame, rather than redrawn
/// per-frame — regenerated only when the geometry they depend on changes.
struct MaskCache {
    private var cornerRect: CGRect?
    private var cornerRadius: CGFloat?
    private var cornerMask: CIImage?

    private var bubbleRect: CGRect?
    private var bubbleShape: CameraShape?
    private var bubbleMask: CIImage?

    mutating func cornerMask(forRect rect: CGRect, radius: CGFloat) -> CIImage {
        if let cornerMask, cornerRect == rect, cornerRadius == radius {
            return cornerMask
        }
        let mask = MaskFactory.roundedRectMask(rect: rect, radius: radius)
        self.cornerRect = rect
        self.cornerRadius = radius
        self.cornerMask = mask
        return mask
    }

    mutating func bubbleMask(forRect rect: CGRect, shape: CameraShape) -> CIImage {
        if let bubbleMask, bubbleRect == rect, bubbleShape == shape {
            return bubbleMask
        }
        let mask = MaskFactory.shapeMask(rect: rect, shape: shape)
        self.bubbleRect = rect
        self.bubbleShape = shape
        self.bubbleMask = mask
        return mask
    }
}

private enum MaskFactory {
    static func roundedRectMask(rect: CGRect, radius: CGFloat) -> CIImage {
        makeMask(extent: rect) { context in
            // Match the editor's native continuous CALayer corner instead of producing
            // the chopped quarter-circle silhouette of `CGPath(roundedRect:)`.
            let path = RoundedRectangle(cornerRadius: radius, style: .continuous)
                .path(in: rect).cgPath
            context.addPath(path)
            context.fillPath()
        }
    }

    static func shapeMask(rect: CGRect, shape: CameraShape) -> CIImage {
        makeMask(extent: rect) { context in
            let path: CGPath
            switch shape {
            case .circle:
                path = CGPath(ellipseIn: rect, transform: nil)
            case .rounded:
                path = RoundedRectangle(cornerRadius: min(rect.width, rect.height) * 0.2, style: .continuous).path(in: rect).cgPath
            case .square:
                path = CGPath(rect: rect, transform: nil)
            }
            context.addPath(path)
            context.fillPath()
        }
    }

    private static func makeMask(extent: CGRect, draw: (CGContext) -> Void) -> CIImage {
        let width = max(1, Int(extent.width.rounded(.up)))
        let height = max(1, Int(extent.height.rounded(.up)))
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let context = CGContext(data: nil, width: width, height: height,
                                       bitsPerComponent: 8, bytesPerRow: 0,
                                       space: colorSpace, bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
            return CIImage.black.cropped(to: extent)
        }
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.translateBy(x: -extent.minX, y: -extent.minY)
        draw(context)

        guard let cgImage = context.makeImage() else {
            return CIImage.black.cropped(to: extent)
        }
        return CIImage(cgImage: cgImage).transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
    }
}

private enum FrameCompositor {
    /// `LayoutMath` produces top-left-origin, y-down geometry (SwiftUI's convention — kept
    /// that way deliberately since `LayoutMathTests` and the live preview depend on it).
    /// Core Image is y-up with the origin at the bottom-left, so every rect coming out of
    /// `layout` is converted at this boundary via `CoordinateFlip.ciRect`, and the y
    /// component of `zoomOffset` (also computed in y-down space) is negated to match.
    static func compose(background: CIImage,
                         screenPixelBuffer: CVPixelBuffer?,
                         privacyRegions: [PrivacyRegion], sourceTime: Double,
                         cameraPixelBuffer: CVPixelBuffer?,
                         cameraBackground: CameraBackgroundEffect?,
                         cameraMask: CIImage?,
                         layout: FrameLayout,
                         primaryVideoFillsFrame: Bool,
                         maskCache: inout MaskCache,
                         outputWidth: Int,
                         outputHeight: Int) -> CIImage {
        let extent = CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight)
        var composed = background.cropped(to: extent)

        let ciVideoRect = CoordinateFlip.ciRect(layout.videoRect, inHeight: CGFloat(outputHeight))
        let ciZoomOffset = CGPoint(x: layout.zoomOffset.x, y: -layout.zoomOffset.y)

        if let screenPixelBuffer {
            let screenImage = screenLayer(from: screenPixelBuffer, privacyRegions: privacyRegions, sourceTime: sourceTime, layout: layout,
                                           ciVideoRect: ciVideoRect, ciZoomOffset: ciZoomOffset,
                                           fillFrame: primaryVideoFillsFrame,
                                           maskCache: &maskCache)
            let sourceWidth = CVPixelBufferGetWidth(screenPixelBuffer)
            let sourceHeight = CVPixelBufferGetHeight(screenPixelBuffer)
            let fillsCanvas = layout.videoRect == extent && layout.cornerRadius == 0 &&
                (primaryVideoFillsFrame ||
                 (sourceHeight > 0 && abs(CGFloat(sourceWidth) / CGFloat(sourceHeight) -
                                          extent.width / extent.height) < 0.001))
            composed = fillsCanvas ? screenImage.cropped(to: extent) : screenImage.composited(over: composed)
        }

        if let cameraPixelBuffer, let bubbleRect = layout.bubbleRect, let bubbleShape = layout.bubbleShape {
            let ciBubbleRect = CoordinateFlip.ciRect(bubbleRect, inHeight: CGFloat(outputHeight))
            let bubbleImage = bubbleLayer(from: cameraPixelBuffer, rect: ciBubbleRect, shape: bubbleShape,
                                           cameraBackground: cameraBackground, cameraMask: cameraMask,
                                           maskCache: &maskCache)
            composed = bubbleImage.composited(over: composed)
        }

        return composed.cropped(to: extent)
    }

    /// Aspect-fits the screen frame into `ciVideoRect` (already flipped to CI's y-up
    /// space), applies the active zoom scale/offset (around the rect's center), crops back
    /// to `ciVideoRect` so a zoomed-in frame never spills past the padding, then rounds the
    /// corners.
    private static func screenLayer(from pixelBuffer: CVPixelBuffer, privacyRegions: [PrivacyRegion], sourceTime: Double, layout: FrameLayout,
                                     ciVideoRect: CGRect, ciZoomOffset: CGPoint, fillFrame: Bool,
                                     maskCache: inout MaskCache) -> CIImage {
        var source = PrivacyRenderer.image(CIImage(cvPixelBuffer: pixelBuffer), regions: privacyRegions, at: sourceTime)
        if !fillFrame, layout.zoomScale == 1, ciZoomOffset == .zero,
           layout.cornerRadius == 0, source.extent == ciVideoRect {
            return source
        }
        if fillFrame {
            // Camera-only footage often comes from a small, noisy built-in webcam and is
            // cropped harder for portrait output. A restrained denoise + luminance sharpen
            // restores local detail without producing the haloing of aggressive filters.
            source = source
                .applyingFilter("CINoiseReduction", parameters: [
                    "inputNoiseLevel": 0.015,
                    "inputSharpness": 0.35
                ])
                .applyingFilter("CISharpenLuminance", parameters: [
                    kCIInputSharpnessKey: 0.22
                ])
        }
        let fitted = fillFrame ? aspectFill(source, into: ciVideoRect) : aspectFit(source, into: ciVideoRect)

        let center = CGPoint(x: ciVideoRect.midX, y: ciVideoRect.midY)
        var transform = CGAffineTransform(translationX: center.x, y: center.y)
        transform = transform.scaledBy(x: layout.zoomScale, y: layout.zoomScale)
        transform = transform.translatedBy(x: -center.x, y: -center.y)
        transform = transform.concatenating(CGAffineTransform(translationX: ciZoomOffset.x, y: ciZoomOffset.y))
        let zoomed = fitted.transformed(by: transform).cropped(to: ciVideoRect)

        guard layout.cornerRadius > 0 else { return zoomed }
        let mask = maskCache.cornerMask(forRect: ciVideoRect, radius: layout.cornerRadius)
        return zoomed.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputMaskImageKey: mask
        ])
    }

    private static func bubbleLayer(from pixelBuffer: CVPixelBuffer, rect: CGRect, shape: CameraShape,
                                     cameraBackground: CameraBackgroundEffect?, cameraMask: CIImage?,
                                     maskCache: inout MaskCache) -> CIImage {
        var source = CIImage(cvPixelBuffer: pixelBuffer)
        if let cameraBackground {
            source = CameraEffectCompositor.apply(cameraBackground, to: source, mask: cameraMask)
        }
        let filled = aspectFill(source, into: rect)
        let mask = maskCache.bubbleMask(forRect: rect, shape: shape)
        return filled.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputMaskImageKey: mask
        ])
    }

    private static func aspectFit(_ image: CIImage, into rect: CGRect) -> CIImage {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return image }
        let scale = min(rect.width / extent.width, rect.height / extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let scaledExtent = scaled.extent
        let offsetX = rect.midX - scaledExtent.midX
        let offsetY = rect.midY - scaledExtent.midY
        return scaled.transformed(by: CGAffineTransform(translationX: offsetX, y: offsetY))
    }

    private static func aspectFill(_ image: CIImage, into rect: CGRect) -> CIImage {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return image }
        let scale = max(rect.width / extent.width, rect.height / extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let scaledExtent = scaled.extent
        let offsetX = rect.midX - scaledExtent.midX
        let offsetY = rect.midY - scaledExtent.midY
        return scaled.transformed(by: CGAffineTransform(translationX: offsetX, y: offsetY)).cropped(to: rect)
    }
}

// MARK: - Cursor overlay

/// Draws the recorded-cursor overlay (`CursorArrow`'s shared shape, plus an optional
/// click-highlight ring per `CursorClickHighlight`) on top of an already-composited
/// frame. `CursorArrow`/`CursorClickHighlight` (both in `EditModel`) own the actual
/// shape/animation math — this type is just the Core Image plumbing that turns that pure
/// geometry into pixels, mirroring `MaskFactory`'s own CGContext-rasterize-once approach.
enum CursorOverlayRenderer {
    /// The arrow's rasterized shape (white fill, black outline) plus its "hotspot" — the
    /// pixel, within `image`'s own bottom-left-origin space, that corresponds to
    /// `CursorArrow.path`'s tip (its `(0, 0)`). Positioning the arrow at on-screen point
    /// `p` means translating `image` by `p - hotspot`, not just `p` — the tip is inset
    /// from the image's own origin by however much headroom the stroke width and the
    /// path's own bounding box needed.
    struct ArrowAsset {
        let image: CIImage
        let hotspot: CGPoint
    }

    /// Brand accent (`#F43F5E` — mirrors `QreataApp.Theme.accent`; `RenderEngine` has no
    /// dependency on `QreataApp` to reference that directly) used for the click-highlight
    /// ring.
    private static let accentColor = CGColor(red: 244.0 / 255, green: 63.0 / 255, blue: 94.0 / 255, alpha: 1)

    /// Rasterizes `CursorArrow.path(size:)` once via `CGContext` — called once per export
    /// (the arrow's pixel size is constant for the whole render), not per frame.
    ///
    /// `CursorArrow.path` is authored y-DOWN (SwiftUI's convention — its point `(0, 18)`
    /// sits visually BELOW the tip `(0, 0)`, matching how the editor preview consumes it
    /// directly with no flip). `CGContext`'s own drawing space is y-UP, so the path's
    /// points are flipped (`y → -y`, a pure vector flip about the tip, no translation —
    /// the SAME rule `RenderLoopLive`'s `ciZoomOffset` already uses to carry a y-down pan
    /// offset into CI space) before rasterizing, so the resulting image's visual
    /// orientation matches the path's own y-down authoring once composited.
    static func makeArrowAsset(size: CGFloat) -> ArrowAsset {
        var flip = CGAffineTransform(scaleX: 1, y: -1)
        guard let cgPath = CursorArrow.path(size: size).copy(using: &flip) else {
            return ArrowAsset(image: .clear, hotspot: .zero)
        }
        let bbox = cgPath.boundingBoxOfPath
        let strokeWidth = max(1, size * 0.06)
        let padding = strokeWidth
        let width = max(1, Int((bbox.width + padding * 2).rounded(.up)))
        let height = max(1, Int((bbox.height + padding * 2).rounded(.up)))

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                       space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return ArrowAsset(image: .clear, hotspot: .zero)
        }
        // The tip `(0, 0)` of `cgPath` lands at this pixel, in the context's own
        // bottom-left-origin space — that's the hotspot callers translate against.
        let hotspot = CGPoint(x: padding - bbox.minX, y: padding - bbox.minY)
        context.translateBy(x: hotspot.x, y: hotspot.y)
        context.addPath(cgPath)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.setLineJoin(.round)
        context.setLineWidth(strokeWidth)
        context.drawPath(using: .fillStroke)

        guard let cgImage = context.makeImage() else { return ArrowAsset(image: .clear, hotspot: .zero) }
        return ArrowAsset(image: CIImage(cgImage: cgImage), hotspot: hotspot)
    }

    /// Composites the cursor (and, if `clickHighlight`, any still-fading click rings) at
    /// `sourceTime` over `composed`. A no-op (returns `composed` unchanged) when the
    /// timeline has no position for `sourceTime` — an empty/all-`.key` timeline, or a
    /// `sourceTime` outside its recorded range would still normally clamp to the nearest
    /// endpoint per `CursorTimeline.position(at:)`, so this really only guards a
    /// genuinely-empty timeline.
    static func compose(over composed: CIImage, timeline: CursorTimeline, sourceTime: Double,
                         arrowAsset: ArrowAsset, clickHighlight: Bool, size: Double,
                         outputWidth: Int, outputHeight: Int, layout: FrameLayout? = nil, cornerMask: CIImage? = nil) -> CIImage {
        guard let position = timeline.position(at: sourceTime) else { return composed }
        let extent = CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight)
        var overlay = CIImage.clear.cropped(to: extent)
        func point(_ x: Double, _ y: Double) -> CGPoint {
            guard let layout else { return pixelPoint(x: x, y: y, outputWidth: outputWidth, outputHeight: outputHeight) }
            let rect = layout.videoRect
            let p = CGPoint(x: rect.midX + (x - 0.5) * rect.width * layout.zoomScale + layout.zoomOffset.x,
                            y: rect.midY + (y - 0.5) * rect.height * layout.zoomScale + layout.zoomOffset.y)
            return CoordinateFlip.ciPoint(p, inHeight: CGFloat(outputHeight))
        }

        if clickHighlight {
            for ring in timeline.clickHighlights(at: sourceTime, size: size) {
                let pixel = point(ring.x, ring.y)
                let highlight = highlightImage(radius: CGFloat(ring.radius), alpha: CGFloat(ring.alpha), atPixel: pixel)
                overlay = highlight.composited(over: overlay)
            }
        }

        let pixel = point(position.x, position.y)
        let translation = CGAffineTransform(translationX: pixel.x - arrowAsset.hotspot.x,
                                            y: pixel.y - arrowAsset.hotspot.y)
        overlay = arrowAsset.image.transformed(by: translation).composited(over: overlay)
        if let layout {
            let rect = CoordinateFlip.ciRect(layout.videoRect, inHeight: CGFloat(outputHeight))
            overlay = overlay.cropped(to: rect)
            if let cornerMask {
                overlay = overlay.applyingFilter("CIBlendWithMask", parameters: [
                    kCIInputMaskImageKey: cornerMask
                ])
            }
        }
        return overlay.composited(over: composed).cropped(to: extent)
    }

    /// `cursor.json`'s `x`/`y` are normalized `0...1`, top-left-origin (see
    /// `SessionHandleLive.normalizedScreenPoint`'s doc comment) — same convention
    /// `LayoutMath` uses, so this is just a scale-by-output-size followed by the same
    /// `CoordinateFlip` every other layer already goes through at the CI boundary.
    private static func pixelPoint(x: Double, y: Double, outputWidth: Int, outputHeight: Int) -> CGPoint {
        let topLeft = CGPoint(x: x * Double(outputWidth), y: y * Double(outputHeight))
        return CoordinateFlip.ciPoint(topLeft, inHeight: CGFloat(outputHeight))
    }

    private static func highlightImage(radius: CGFloat, alpha: CGFloat, atPixel point: CGPoint) -> CIImage {
        guard radius > 0, alpha > 0 else { return .clear }
        let diameter = radius * 2
        let dimension = max(1, Int(diameter.rounded(.up)))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil, width: dimension, height: dimension, bitsPerComponent: 8, bytesPerRow: 0,
                                       space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return .clear
        }
        context.setFillColor(accentColor.copy(alpha: alpha) ?? accentColor)
        context.fillEllipse(in: CGRect(x: 0, y: 0, width: diameter, height: diameter))
        guard let cgImage = context.makeImage() else { return .clear }
        return CIImage(cgImage: cgImage).transformed(by: CGAffineTransform(translationX: point.x - radius, y: point.y - radius))
    }
}
