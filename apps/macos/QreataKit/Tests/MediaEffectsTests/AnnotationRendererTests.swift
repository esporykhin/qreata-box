import XCTest
import CoreImage
import EditModel
@testable import MediaEffects

final class AnnotationRendererTests: XCTestCase {
    private let context = CIContext(options: [.useSoftwareRenderer: true])
    private let size = CGSize(width: 200, height: 100)

    private func stroke(_ shape: ScreenAnnotation.Shape, _ points: [CGPoint], opacity: Double = 1,
                        width: Double = 0.08) -> ScreenAnnotation {
        ScreenAnnotation(shape: shape, points: points, red: 1, green: 0, blue: 0, opacity: opacity, lineWidth: width)
    }

    func testNothingVisibleProducesNoOverlay() {
        XCTAssertNil(AnnotationRenderer.overlay([], size: size))
        XCTAssertNil(AnnotationRenderer.overlay([stroke(.freehand, [CGPoint(x: 0.5, y: 0.5)], opacity: 0)], size: size))
        XCTAssertNil(AnnotationRenderer.overlay([stroke(.freehand, [])], size: size))
    }

    func testFreehandUsesTopLeftCoordinates() throws {
        // A horizontal line near the TOP of the frame: Core Image row 85 of 100.
        let line = stroke(.freehand, [CGPoint(x: 0.2, y: 0.15), CGPoint(x: 0.8, y: 0.15)])
        let output = try composite([line])
        XCTAssertEqual(pixel(output, x: 100, y: 85), [255, 0, 0])
        XCTAssertEqual(pixel(output, x: 100, y: 15), [255, 255, 255])
        XCTAssertEqual(pixel(output, x: 100, y: 50), [255, 255, 255])
    }

    func testOverlayIsLimitedToTouchedBounds() throws {
        let line = stroke(.freehand, [CGPoint(x: 0.4, y: 0.5), CGPoint(x: 0.6, y: 0.5)], width: 0.04)
        let overlay = try XCTUnwrap(AnnotationRenderer.overlay([line], size: CGSize(width: 3840, height: 2160)))
        XCTAssertLessThan(overlay.extent.width * overlay.extent.height, 3840 * 2160 / 4)
        XCTAssertTrue(CGRect(x: 0, y: 0, width: 3840, height: 2160).contains(overlay.extent))
    }

    func testRectangleStrokesBorderAndLeavesInteriorUntouched() throws {
        let box = stroke(.rectangle, [CGPoint(x: 0.25, y: 0.2), CGPoint(x: 0.75, y: 0.8)], width: 0.06)
        let output = try composite([box])
        XCTAssertEqual(pixel(output, x: 100, y: 80), [255, 0, 0])
        XCTAssertEqual(pixel(output, x: 50, y: 50), [255, 0, 0])
        XCTAssertEqual(pixel(output, x: 100, y: 50), [255, 255, 255])
    }

    func testArrowReachesItsTip() throws {
        let arrow = stroke(.arrow, [CGPoint(x: 0.1, y: 0.5), CGPoint(x: 0.9, y: 0.5)], width: 0.06)
        let output = try composite([arrow])
        XCTAssertEqual(pixel(output, x: 60, y: 50), [255, 0, 0])
        XCTAssertEqual(pixel(output, x: 168, y: 50), [255, 0, 0])
        XCTAssertEqual(pixel(output, x: 190, y: 50), [255, 255, 255])
        // The head is wider than the shaft.
        XCTAssertEqual(pixel(output, x: 158, y: 56), [255, 0, 0])
        XCTAssertEqual(pixel(output, x: 60, y: 58), [255, 255, 255])
    }

    func testTranslucentStrokeBlendsOnceWhereItCrossesItself() throws {
        let cross = stroke(.freehand, [CGPoint(x: 0.2, y: 0.5), CGPoint(x: 0.8, y: 0.5),
                                       CGPoint(x: 0.5, y: 0.5)], opacity: 0.4, width: 0.2)
        let output = try composite([cross])
        let single = pixel(output, x: 50, y: 50), doubled = pixel(output, x: 130, y: 50)
        XCTAssertEqual(single, doubled)
        XCTAssertGreaterThan(single[1], 100)
        XCTAssertLessThan(single[1], 230)
    }

    func testOutOfFrameMarksAreClipped() {
        let far = stroke(.freehand, [CGPoint(x: 3, y: 3), CGPoint(x: 4, y: 4)])
        XCTAssertNil(AnnotationRenderer.overlay([far], size: size))
        XCTAssertTrue(AnnotationRenderer.bounds(of: [far], size: size).isEmpty)
    }

    private func composite(_ annotations: [ScreenAnnotation]) throws -> CIImage {
        let background = CIImage(color: .white).cropped(to: CGRect(origin: .zero, size: size))
        let overlay = try XCTUnwrap(AnnotationRenderer.overlay(annotations, size: size))
        return overlay.composited(over: background).cropped(to: background.extent)
    }

    /// Core Image coordinates: y grows upward.
    private func pixel(_ image: CIImage, x: Int, y: Int) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: 4)
        context.render(image, toBitmap: &data, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return Array(data.prefix(3))
    }
}
