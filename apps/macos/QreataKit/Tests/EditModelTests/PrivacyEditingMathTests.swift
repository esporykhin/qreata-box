import XCTest
@testable import EditModel

final class PrivacyEditingMathTests: XCTestCase {
    func testDrawingAccountsForPaddingZoomAndPan() {
        let rect = PrivacyEditingMath.imageRect(videoRect: CGRect(x: 100, y: 50, width: 800, height: 450),
            sourceSize: CGSize(width: 1920, height: 1080), zoom: 2, offset: CGPoint(x: -100, y: 50))
        let selected = CGRect(x: rect.minX + rect.width * 0.25, y: rect.minY + rect.height * 0.2,
                              width: rect.width * 0.1, height: rect.height * 0.3)
        let normalized = PrivacyEditingMath.normalized(selected, in: rect)
        XCTAssertEqual(normalized.minX, 0.25, accuracy: 0.00001)
        XCTAssertEqual(normalized.minY, 0.2, accuracy: 0.00001)
        XCTAssertEqual(normalized.width, 0.1, accuracy: 0.00001)
        XCTAssertEqual(normalized.height, 0.3, accuracy: 0.00001)
    }
    func testMovePreservesEditedDurationAcrossCutAndSpeed() {
        let segments = [EditSegment(id: "a", start: 0, end: 4), EditSegment(id: "b", start: 10, end: 18, speed: 2)]
        let region = PrivacyRegion(x: 0, y: 0, width: 0.2, height: 0.2, start: 1, end: 3)
        let moved = PrivacyEditingMath.timing(region, drag: .move, delta: 4, segments: segments)
        XCTAssertEqual(moved.start, 12)
        XCTAssertEqual(moved.end, 16)
        let clamped = PrivacyEditingMath.timing(region, drag: .move, delta: 99, segments: segments)
        XCTAssertEqual(clamped.start, 14)
        XCTAssertEqual(clamped.end, 18)
    }
    func testTrimClampsToTimelineAndDoesNotInvert() {
        let segments = [EditSegment(id: "a", start: 0, end: 10)]
        let region = PrivacyRegion(x: 0, y: 0, width: 0.2, height: 0.2, start: 2, end: 5)
        let left = PrivacyEditingMath.timing(region, drag: .start, delta: 99, segments: segments)
        XCTAssertEqual(left.start, 5 - 1 / 30, accuracy: 0.00001)
        let right = PrivacyEditingMath.timing(region, drag: .end, delta: 99, segments: segments)
        XCTAssertEqual(right.start, 2)
        XCTAssertEqual(right.end, 10)
    }
}
