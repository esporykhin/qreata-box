import CoreImage
import Vision

/// Runs Vision's person-segmentation on individual camera frames for the camera-bubble
/// virtual-background effects (`RenderLoopLive`). Talks to Vision/Core Image directly, so
/// — like the rest of this module's `Live`-suffixed files — it's excluded from the
/// coverage gate; there is nothing pure to unit-test here (see the module doc comment on
/// `RenderLoopLive`).
public final class PersonSegmentationLive {
    /// Reused across every `mask(for:)` call — Vision request objects are safe (and
    /// intended) to run repeatedly rather than being recreated per frame.
    private let request = VNGeneratePersonSegmentationRequest()
    /// Single handler reused across every call, per Apple's guidance for driving repeated
    /// Vision requests off a live frame stream (avoids the per-frame allocation a fresh
    /// `VNImageRequestHandler` would cost). Not thread-hopped — callers (`RenderLoopLive`,
    /// `CameraPreviewWindowController`) already serialize access to a given instance.
    private let handler = VNSequenceRequestHandler()
    /// Single Metal-backed context reused for the downscale render below — never recreated
    /// per frame, matching this type's own "reuse the Vision request" policy.
    private let ciContext: CIContext
    /// Long-side cap (points) for the frame actually handed to Vision. Segmentation masks
    /// are low-frequency (a soft person/background boundary), so running Vision against a
    /// small frame and upscaling the resulting mask back to the source frame's size (done
    /// unconditionally below, via the existing scale-to-`pixelBuffer` transform) is
    /// visually free for this use case and several times cheaper than running it against a
    /// full-resolution camera frame — this is what makes `.fast` + live preview keep up
    /// with a 30fps feed instead of visibly stuttering.
    private let maxDownscaledDimension: CGFloat

    private var pixelBufferPool: CVPixelBufferPool?
    private var pooledWidth = 0
    private var pooledHeight = 0

    /// - Parameters:
    ///   - quality: Vision's `qualityLevel` for the segmentation request. Live preview
    ///     (`CameraPreviewWindowController`) passes `.fast` — visible stutter is worse than
    ///     a slightly softer mask edge for a small floating bubble. Export
    ///     (`RenderLoopLive`) and the editor bubble also use `.fast` at a smaller input
    ///     size because their visible camera layer is only a fraction of the canvas.
    ///   - maxDownscaledDimension: Long-side cap, in the source frame's own pixel units,
    ///     for the frame actually handed to Vision. `0` (or any value at or above the
    ///     frame's own long side) disables downscaling.
    public init(quality: VNGeneratePersonSegmentationRequest.QualityLevel = .balanced,
                maxDownscaledDimension: CGFloat = 384,
                ciContext sharedContext: CIContext? = nil) {
        request.qualityLevel = quality
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        self.maxDownscaledDimension = maxDownscaledDimension
        if let sharedContext {
            ciContext = sharedContext
        } else if let device = MTLCreateSystemDefaultDevice() {
            ciContext = CIContext(mtlDevice: device)
        } else {
            ciContext = CIContext()
        }
    }

    /// Returns a grayscale mask (white = person) scaled to `pixelBuffer`'s own extent, or
    /// `nil` if Vision found no result or the request failed — callers treat `nil` as "no
    /// effect this frame" rather than raising an error, per the export's error-resilience
    /// policy (see `RenderLoopLive`'s doc comment).
    public func mask(for pixelBuffer: CVPixelBuffer) -> CIImage? {
        let frameWidth = CVPixelBufferGetWidth(pixelBuffer)
        let frameHeight = CVPixelBufferGetHeight(pixelBuffer)
        guard frameWidth > 0, frameHeight > 0 else { return nil }

        let visionBuffer = downscaledBuffer(from: pixelBuffer, frameWidth: frameWidth, frameHeight: frameHeight)
            ?? pixelBuffer

        do {
            try handler.perform([request], on: visionBuffer)
        } catch {
            return nil
        }
        guard let result = request.results?.first else { return nil }

        let maskImage = CIImage(cvPixelBuffer: result.pixelBuffer)
        let maskExtent = maskImage.extent
        guard maskExtent.width > 0, maskExtent.height > 0 else { return nil }

        // Scales the mask up to the ORIGINAL frame's size regardless of what size Vision
        // actually ran against — this is what makes the downscale above visually free to
        // callers: they always get a mask sized to `pixelBuffer`, never to `visionBuffer`.
        let scaleX = CGFloat(frameWidth) / maskExtent.width
        let scaleY = CGFloat(frameHeight) / maskExtent.height
        return maskImage.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
    }

    /// Renders a downscaled copy of `pixelBuffer` into a reused pool buffer, or `nil` when
    /// downscaling is disabled, unnecessary (frame already at/under the cap), or the render
    /// fails for any reason — callers fall back to the full-resolution buffer in that case,
    /// matching this type's "never block the frame" error policy.
    private func downscaledBuffer(from pixelBuffer: CVPixelBuffer, frameWidth: Int, frameHeight: Int) -> CVPixelBuffer? {
        guard maxDownscaledDimension > 0 else { return nil }
        let longSide = CGFloat(max(frameWidth, frameHeight))
        guard longSide > maxDownscaledDimension else { return nil }

        let scale = maxDownscaledDimension / longSide
        let targetWidth = max(1, Int((CGFloat(frameWidth) * scale).rounded()))
        let targetHeight = max(1, Int((CGFloat(frameHeight) * scale).rounded()))

        guard let pool = pool(width: targetWidth, height: targetHeight) else { return nil }
        var outBuffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &outBuffer)
        guard status == kCVReturnSuccess, let outBuffer else { return nil }

        let source = CIImage(cvPixelBuffer: pixelBuffer)
        let transform = CGAffineTransform(scaleX: scale, y: scale)
        let scaled = source.transformed(by: transform)
        ciContext.render(scaled, to: outBuffer)
        return outBuffer
    }

    /// Lazily creates (and re-creates on size change — e.g. camera resolution switch) a
    /// `CVPixelBufferPool` sized for the downscaled frame, so the common case (same camera,
    /// same target size every call) allocates a fresh `CVPixelBuffer` from the pool rather
    /// than hitting the system allocator per frame.
    private func pool(width: Int, height: Int) -> CVPixelBufferPool? {
        if let pixelBufferPool, pooledWidth == width, pooledHeight == height {
            return pixelBufferPool
        }
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
        pixelBufferPool = pool
        pooledWidth = width
        pooledHeight = height
        return pool
    }
}
