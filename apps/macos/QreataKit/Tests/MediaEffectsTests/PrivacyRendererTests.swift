import XCTest
import AVFoundation
import CoreImage
import EditModel
@testable import MediaEffects

final class PrivacyRendererTests: XCTestCase {
    private let context = CIContext(options: [.useSoftwareRenderer: true])
    func testSolidUsesTopLeftCoordinatesAndTimeRange() {
        let source = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 100, height: 100))
        let region = PrivacyRegion(x: 0.1, y: 0.1, width: 0.3, height: 0.2, mode: .solid, start: 2, end: 4)
        for time in [1.0, 2, 3.9, 4] {
            let output = PrivacyRenderer.image(source, regions: [region], at: time)
            XCTAssertEqual(red(output, x: 20, y: 80), time >= 2 && time < 4 ? 0 : 255)
            XCTAssertEqual(red(output, x: 20, y: 20), 255)
            XCTAssertEqual(red(output, x: 80, y: 80), 255)
        }
    }
    func testOverlappingBlurCannotRevealSolidRedaction() {
        let source = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 100, height: 100))
        let solid = PrivacyRegion(x: 0, y: 0, width: 0.5, height: 0.5, mode: .solid)
        let blur = PrivacyRegion(x: 0, y: 0, width: 1, height: 1)
        let result = PrivacyRenderer.image(source, regions: [solid, blur], at: 0)
        XCTAssertEqual(red(result, x: 20, y: 80), 0)
    }

    func testBlurChangesOnlySelectedRegion() {
        let source = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 1080, height: 1080))
        let stripe = CIImage(color: .white).cropped(to: CGRect(x: 450, y: 0, width: 20, height: 1080)).composited(over: source)
        let region = PrivacyRegion(x: 0.3, y: 0.3, width: 0.4, height: 0.4, strength: 40)
        let output = PrivacyRenderer.image(stripe, regions: [region], at: 0)
        XCTAssertLessThan(red(output, x: 460, y: 540), 160)
        XCTAssertGreaterThan(red(output, x: 480, y: 540), 0)
        XCTAssertEqual(red(output, x: 460, y: 100), 255)
        XCTAssertEqual(output.extent, stripe.extent)
    }
    func testLiveProcessorPreservesTimingAndProtectsPixels() throws {
        var pixel: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 100, 100, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixel), kCVReturnSuccess)
        let input = try XCTUnwrap(pixel)
        context.render(CIImage(color: .white), to: input)
        var description: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: input, formatDescriptionOut: &description)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMTime(value: 123, timescale: 30), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: input,
            formatDescription: try XCTUnwrap(description), sampleTiming: &timing, sampleBufferOut: &sample)
        let original = try XCTUnwrap(sample)
        let processor = RecordingPrivacyProcessor()
        let region = PrivacyRegion(x: 0, y: 0, width: 0.5, height: 0.5, mode: .solid)
        let output = try XCTUnwrap(processor.process(original, regions: [region]))
        XCTAssertEqual(output.presentationTimeStamp, original.presentationTimeStamp)
        XCTAssertEqual(output.duration, original.duration)
        let image = CIImage(cvPixelBuffer: try XCTUnwrap(output.imageBuffer))
        XCTAssertEqual(red(image, x: 20, y: 80), 0)
        XCTAssertEqual(red(image, x: 80, y: 80), 255)
        XCTAssertEqual(red(CIImage(cvPixelBuffer: input), x: 20, y: 80), 255)
        var retained = [output]
        for _ in 0..<5 { retained.append(try XCTUnwrap(processor.process(original, regions: [region]))) }
        XCTAssertNil(processor.process(original, regions: [region]), "Pool exhaustion must never return raw input")
        XCTAssertEqual(retained.count, 6)
    }
    private func red(_ image: CIImage, x: Int, y: Int) -> UInt8 {
        var bytes = [UInt8](repeating: 0, count: 4)
        context.render(image, toBitmap: &bytes, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        return bytes[0]
    }
}
