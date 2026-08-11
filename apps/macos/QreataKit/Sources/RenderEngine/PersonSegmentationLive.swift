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

    public init() {
        request.qualityLevel = .balanced
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
    }

    /// Returns a grayscale mask (white = person) scaled to `pixelBuffer`'s own extent, or
    /// `nil` if Vision found no result or the request failed — callers treat `nil` as "no
    /// effect this frame" rather than raising an error, per the export's error-resilience
    /// policy (see `RenderLoopLive`'s doc comment).
    public func mask(for pixelBuffer: CVPixelBuffer) -> CIImage? {
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let result = request.results?.first else { return nil }

        let maskImage = CIImage(cvPixelBuffer: result.pixelBuffer)
        let frameWidth = CVPixelBufferGetWidth(pixelBuffer)
        let frameHeight = CVPixelBufferGetHeight(pixelBuffer)
        let maskExtent = maskImage.extent
        guard maskExtent.width > 0, maskExtent.height > 0 else { return nil }

        let scaleX = CGFloat(frameWidth) / maskExtent.width
        let scaleY = CGFloat(frameHeight) / maskExtent.height
        return maskImage.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
    }
}
