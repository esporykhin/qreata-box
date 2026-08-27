import CoreGraphics
import XCTest
@testable import QreataApp

final class CursorCaptureGeometryTests: XCTestCase {
    func testNormalizesGlobalPointInsideSelectedDisplayToTopLeftCoordinates() throws {
        // A secondary display positioned left/below the main display is the regression
        // case: using NSScreen.main made this point clamp to an edge in cursor.json.
        let geometry = CursorCaptureGeometry(frame: CGRect(x: -1920, y: -200, width: 1920, height: 1080))

        let point = try XCTUnwrap(geometry.normalizedPoint(CGPoint(x: -960, y: 340)))

        XCTAssertEqual(point.x, 0.5, accuracy: 0.000_001)
        XCTAssertEqual(point.y, 0.5, accuracy: 0.000_001)
    }

    func testRejectsPointerEventFromAnotherDisplayInsteadOfClampingItToAnEdge() {
        let geometry = CursorCaptureGeometry(frame: CGRect(x: 100, y: 50, width: 1000, height: 800))

        XCTAssertNil(geometry.normalizedPoint(CGPoint(x: 50, y: 450)))
        XCTAssertNil(geometry.normalizedPoint(CGPoint(x: 1_200, y: 450)))
    }

    func testNormalizesNearAllFourEdges() throws {
        let geometry = CursorCaptureGeometry(frame: CGRect(x: 10, y: 20, width: 100, height: 200))

        let bottomLeft = try XCTUnwrap(geometry.normalizedPoint(CGPoint(x: 10, y: 20)))
        let nearTopRight = try XCTUnwrap(geometry.normalizedPoint(CGPoint(x: 109.999, y: 219.999)))

        XCTAssertEqual(bottomLeft.x, 0, accuracy: 0.000_001)
        XCTAssertEqual(bottomLeft.y, 1, accuracy: 0.000_001)
        XCTAssertEqual(nearTopRight.x, 1, accuracy: 0.000_1)
        XCTAssertEqual(nearTopRight.y, 0, accuracy: 0.000_1)
    }

    func testPermissionlessButtonPollingProducesOneDownAndOneUp() {
        let polling = CursorClickPolling(pressedMouseButtons: 0)

        XCTAssertNil(polling.transition(pressedMouseButtons: 0))
        XCTAssertEqual(polling.transition(pressedMouseButtons: 1), true)
        XCTAssertNil(polling.transition(pressedMouseButtons: 1))
        XCTAssertEqual(polling.transition(pressedMouseButtons: 0), false)
    }

    func testButtonPollingStartsWithoutInventingAClickForAnAlreadyHeldButton() {
        let polling = CursorClickPolling(pressedMouseButtons: 1)

        XCTAssertNil(polling.transition(pressedMouseButtons: 1))
        XCTAssertEqual(polling.transition(pressedMouseButtons: 0), false)
    }

    func testPollingFallbackDependsOnMonitorInstallation() {
        XCTAssertTrue(CursorClickPolling.usesPollingFallback(globalMonitorInstalled: false))
        XCTAssertFalse(CursorClickPolling.usesPollingFallback(globalMonitorInstalled: true))
    }
}
