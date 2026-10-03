import AVFoundation
import CoreImage
import EditModel

public enum PrivacyRenderer {
    public static func image(_ source: CIImage, regions: [PrivacyRegion], at time: Double) -> CIImage {
        let extent = source.extent
        var result = source
        // Solid redactions always win over overlapping blur regions.
        let ordered = regions.filter { $0.mode == .blur } + regions.filter { $0.mode == .solid }
        for region in ordered where region.isActive(at: time) {
            guard region.x.isFinite, region.y.isFinite, region.width.isFinite, region.height.isFinite,
                  region.width > 0, region.height > 0 else { continue }
            let rect = CGRect(x: extent.minX + region.x * extent.width,
                              y: extent.minY + (1 - region.y - region.height) * extent.height,
                              width: region.width * extent.width, height: region.height * extent.height)
                .integral.intersection(extent)
            guard !rect.isNull, !rect.isEmpty else { continue }
            let overlay: CIImage
            switch region.mode {
            case .solid:
                overlay = CIImage(color: .black).cropped(to: rect)
            case .blur:
                let radius = min(80, max(4, region.strength.isFinite ? region.strength : 24)) * extent.height / 1080
                // Restrict the filter input to the affected area plus its sampling margin.
                overlay = source.clampedToExtent()
                    .cropped(to: rect.insetBy(dx: -radius * 3, dy: -radius * 3))
                    .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
                    .cropped(to: rect)
            }
            result = overlay.composited(over: result)
        }
        return result.cropped(to: extent)
    }

    public static func composition(asset: AVAsset, regions: [PrivacyRegion], leadIn: Double) -> AVVideoComposition? {
        guard !regions.isEmpty else { return nil }
        return AVVideoComposition(asset: asset, applyingCIFiltersWithHandler: { request in
            request.finish(with: image(request.sourceImage, regions: regions,
                                       at: request.compositionTime.seconds - leadIn), context: nil)
        })
    }
}

/// Serial-queue confined. The pool caps outstanding processed frames; exhaustion drops
/// a frame instead of allocating without bound or allowing an unredacted frame through.
public final class RecordingPrivacyProcessor {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var pool: CVPixelBufferPool?
    private var size: CGSize = .zero
    /// Recording-time drawings, already positioned for the frame (see `AnnotationRenderer`).
    /// Composited above every redaction so a mark stays readable over a blurred area.
    public var overlay: CIImage?
    public init() {}

    public func process(_ sample: CMSampleBuffer, regions: [PrivacyRegion]) -> CMSampleBuffer? {
        guard !regions.isEmpty || overlay != nil else { return sample }
        guard let input = sample.imageBuffer else { return nil }
        let width = CVPixelBufferGetWidth(input), height = CVPixelBufferGetHeight(input)
        if pool == nil || size != CGSize(width: width, height: height) {
            pool = nil
            size = CGSize(width: width, height: height)
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
                kCVPixelBufferMetalCompatibilityKey as String: true
            ]
            guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool) == kCVReturnSuccess else { return nil }
        }
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        let auxiliary = [kCVPixelBufferPoolAllocationThresholdKey as String: 6] as CFDictionary
        guard CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pool, auxiliary, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        // Recording regions have no time limits: every saved frame must be protected.
        let protected = regions.map { region -> PrivacyRegion in
            var value = region; value.start = 0; value.end = nil; return value
        }
        let redacted = PrivacyRenderer.image(CIImage(cvPixelBuffer: input), regions: protected, at: 0)
        let result = overlay.map { $0.composited(over: redacted).cropped(to: redacted.extent) } ?? redacted
        context.render(result, to: buffer, bounds: CGRect(origin: .zero, size: size),
                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        var description: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
                    imageBuffer: buffer, formatDescriptionOut: &description) == noErr,
              let description else { return nil }
        var timing = CMSampleTimingInfo(duration: sample.duration, presentationTimeStamp: sample.presentationTimeStamp,
                                       decodeTimeStamp: sample.decodeTimeStamp)
        var output: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer,
                    formatDescription: description, sampleTiming: &timing, sampleBufferOut: &output) == noErr else { return nil }
        return output
    }
}
