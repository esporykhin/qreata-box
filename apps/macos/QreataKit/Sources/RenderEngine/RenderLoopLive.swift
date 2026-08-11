import AVFoundation
import CoreImage
import EditModel
import Foundation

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
                               outputURL: URL,
                               progress: @escaping (Double) -> Void,
                               isCancelled: @escaping () -> Bool) async throws {
        try? FileManager.default.removeItem(at: outputURL)

        let writerContext = try makeWriterContext(plan: plan, outputURL: outputURL)
        let ciContext = makeCIContext()
        let backgroundImage = BackgroundImageLive.makeImage(spec: background, width: plan.width, height: plan.height)

        var screenCursor = SegmentFrameCursor(url: screenURL, ranges: plan.screenRanges)
        var cameraCursor = cameraURL.map { SegmentFrameCursor(url: $0, ranges: plan.cameraRanges) }
        var maskCache = MaskCache()
        let segmentation = PersonSegmentationLive()

        let totalFrames = plan.frames.count
        let progressStep = max(1, totalFrames / 33) // ~every 3%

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
                let screenFileTime = max(0, frame.sourceTime + plan.leadIns.screen)
                let cameraFileTime = max(0, frame.sourceTime + plan.leadIns.camera)
                let screenPixelBuffer = await screenCursor.frame(atFileTime: screenFileTime)
                let cameraPixelBuffer = await cameraCursor?.frame(atFileTime: cameraFileTime)

                let layout = LayoutMath.frameLayout(atSource: frame.sourceTime, state: state,
                                                     outputWidth: plan.width, outputHeight: plan.height)

                let composed = FrameCompositor.compose(background: backgroundImage,
                                                         screenPixelBuffer: screenPixelBuffer,
                                                         cameraPixelBuffer: cameraPixelBuffer,
                                                         cameraBackground: state.cameraLayer?.background,
                                                         segmentation: segmentation,
                                                         layout: layout,
                                                         maskCache: &maskCache,
                                                         outputWidth: plan.width,
                                                         outputHeight: plan.height)

                try appendFrame(composed, outputTime: frame.outputTime, context: writerContext, ciContext: ciContext)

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
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device)
        }
        return CIContext()
    }

    private static func appendFrame(_ image: CIImage, outputTime: Double, context: WriterContext, ciContext: CIContext) throws {
        guard let pool = context.adaptor.pixelBufferPool else {
            throw RenderError.writerFailed("no pixel buffer pool")
        }
        var pixelBufferOut: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBufferOut)
        guard status == kCVReturnSuccess, let pixelBuffer = pixelBufferOut else {
            throw RenderError.writerFailed("could not allocate pixel buffer")
        }
        ciContext.render(image, to: pixelBuffer)

        // Synchronous pump: `expectsMediaDataInRealTime = false` means there's no
        // `requestMediaDataWhenReady` callback driving this, so we just poll — a 2ms sleep
        // is short enough not to bottleneck a multi-hundred-frame export but long enough to
        // not spin the CPU waiting on the writer's internal encode queue to drain.
        while !context.input.isReadyForMoreMediaData {
            usleep(2_000)
        }

        let pts = CMTime(seconds: outputTime, preferredTimescale: 600)
        guard context.adaptor.append(pixelBuffer, withPresentationTime: pts) else {
            throw RenderError.writerFailed(context.writer.error?.localizedDescription ?? "append failed")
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
    private var readers: [SegmentReader]
    private var readerIndex = 0
    private var lastPixelBuffer: CVPixelBuffer?
    private var pendingPixelBuffer: CVPixelBuffer?
    private var pendingPTS: Double?

    init(url: URL, ranges: [SegmentReadRange]) {
        self.readers = ranges.compactMap { range in
            range.fileEnd > range.fileStart ? SegmentReader(url: url, range: range) : nil
        }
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
            if let (pts, buffer) = await readers[readerIndex].next() {
                pendingPTS = pts
                pendingPixelBuffer = buffer
                return
            }
            readerIndex += 1
        }
    }
}

/// Reads BGRA pixel buffers from one segment's `timeRange` of a source track file.
private final class SegmentReader {
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?
    private var started = false

    init(url: URL, range: SegmentReadRange) {
        self.url = url
        self.range = range
    }

    private let url: URL
    private let range: SegmentReadRange

    /// Returns the next `(presentationTimeSeconds, pixelBuffer)` pair, or `nil` once this
    /// segment's reader is exhausted or could not be set up (missing/invalid video track —
    /// treated as "no content" for this segment rather than a fatal render error).
    func next() async -> (Double, CVPixelBuffer)? {
        if !started {
            started = true
            await setUp()
        }
        guard let output else { return nil }
        guard let sampleBuffer = output.copyNextSampleBuffer(),
              let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return nil
        }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        return (pts, imageBuffer)
    }

    private func setUp() async {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else { return }

        guard let assetReader = try? AVAssetReader(asset: asset) else { return }
        let settings: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        let trackOutput = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        trackOutput.alwaysCopiesSampleData = false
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
            let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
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
                path = CGPath(roundedRect: rect, cornerWidth: rect.width * 0.2, cornerHeight: rect.height * 0.2, transform: nil)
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
                         cameraPixelBuffer: CVPixelBuffer?,
                         cameraBackground: CameraBackgroundEffect?,
                         segmentation: PersonSegmentationLive,
                         layout: FrameLayout,
                         maskCache: inout MaskCache,
                         outputWidth: Int,
                         outputHeight: Int) -> CIImage {
        let extent = CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight)
        var composed = background.cropped(to: extent)

        let ciVideoRect = CoordinateFlip.ciRect(layout.videoRect, inHeight: CGFloat(outputHeight))
        let ciZoomOffset = CGPoint(x: layout.zoomOffset.x, y: -layout.zoomOffset.y)

        if let screenPixelBuffer {
            let screenImage = screenLayer(from: screenPixelBuffer, layout: layout,
                                           ciVideoRect: ciVideoRect, ciZoomOffset: ciZoomOffset,
                                           maskCache: &maskCache)
            composed = screenImage.composited(over: composed)
        }

        if let cameraPixelBuffer, let bubbleRect = layout.bubbleRect, let bubbleShape = layout.bubbleShape {
            let ciBubbleRect = CoordinateFlip.ciRect(bubbleRect, inHeight: CGFloat(outputHeight))
            let bubbleImage = bubbleLayer(from: cameraPixelBuffer, rect: ciBubbleRect, shape: bubbleShape,
                                           cameraBackground: cameraBackground, segmentation: segmentation,
                                           maskCache: &maskCache)
            composed = bubbleImage.composited(over: composed)
        }

        return composed.cropped(to: extent)
    }

    /// Aspect-fits the screen frame into `ciVideoRect` (already flipped to CI's y-up
    /// space), applies the active zoom scale/offset (around the rect's center), crops back
    /// to `ciVideoRect` so a zoomed-in frame never spills past the padding, then rounds the
    /// corners.
    private static func screenLayer(from pixelBuffer: CVPixelBuffer, layout: FrameLayout,
                                     ciVideoRect: CGRect, ciZoomOffset: CGPoint, maskCache: inout MaskCache) -> CIImage {
        let source = CIImage(cvPixelBuffer: pixelBuffer)
        let fitted = aspectFit(source, into: ciVideoRect)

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
                                     cameraBackground: CameraBackgroundEffect?, segmentation: PersonSegmentationLive,
                                     maskCache: inout MaskCache) -> CIImage {
        var source = CIImage(cvPixelBuffer: pixelBuffer)
        if let cameraBackground {
            source = VirtualBackground.apply(cameraBackground, to: source, pixelBuffer: pixelBuffer, segmentation: segmentation)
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

// MARK: - Virtual background

/// Applies a `CameraBackgroundEffect` to one camera frame using Vision person
/// segmentation: the person stays in front of either a blurred version of the same frame
/// or a solid color, composited via the segmentation mask. Any failure along the way
/// (Vision finds no person, the request errors) degrades to the untouched frame — a
/// missing effect never fails the export, per this file's error-resilience policy.
private enum VirtualBackground {
    static func apply(_ effect: CameraBackgroundEffect, to source: CIImage,
                       pixelBuffer: CVPixelBuffer, segmentation: PersonSegmentationLive) -> CIImage {
        guard let personMask = segmentation.mask(for: pixelBuffer) else { return source }
        let background = backgroundImage(for: effect, source: source)
        return source.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: background,
            kCIInputMaskImageKey: personMask
        ])
    }

    private static func backgroundImage(for effect: CameraBackgroundEffect, source: CIImage) -> CIImage {
        switch effect {
        case .blur(let intensity):
            return blurredImage(source, intensity: intensity)
        case .color(let hex):
            return CIImage(color: ciColor(hex: hex)).cropped(to: source.extent)
        }
    }

    private static func blurredImage(_ source: CIImage, intensity: Double) -> CIImage {
        source
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: intensity * 20])
            .cropped(to: source.extent)
    }

    /// Parses a `#RGB`/`#RRGGBB` hex string; malformed input falls back to opaque black
    /// rather than failing the render.
    private static func ciColor(hex raw: String) -> CIColor {
        var hex = raw
        if hex.hasPrefix("#") { hex.removeFirst() }
        hex = hex.lowercased()

        let components: (r: Int, g: Int, b: Int)?
        switch hex.count {
        case 3:
            components = shortHexDigits(hex).map { (r: $0.r * 17, g: $0.g * 17, b: $0.b * 17) }
        case 6:
            if let value = UInt32(hex, radix: 16) {
                components = (Int((value >> 16) & 0xFF), Int((value >> 8) & 0xFF), Int(value & 0xFF))
            } else {
                components = nil
            }
        default:
            components = nil
        }

        guard let components else { return CIColor.black }
        return CIColor(red: Double(components.r) / 255, green: Double(components.g) / 255,
                        blue: Double(components.b) / 255, alpha: 1)
    }

    private static func shortHexDigits(_ hex: String) -> (r: Int, g: Int, b: Int)? {
        let chars = Array(hex)
        guard chars.count == 3,
              let r = chars[0].hexDigitValue, let g = chars[1].hexDigitValue, let b = chars[2].hexDigitValue else {
            return nil
        }
        return (r, g, b)
    }
}
