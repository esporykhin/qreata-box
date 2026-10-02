import XCTest
@testable import QreataApp

final class ElementPrivacyGeometryTests: XCTestCase {
    func testOwnControlsBlockSelectionOfUnderlyingApp() {
        let rect = CGRect(x: 100, y: 100, width: 200, height: 100)
        let own = ElementPrivacyTracker.Window(id: 1, pid: 10, rect: rect, layer: 0)
        let other = ElementPrivacyTracker.Window(id: 2, pid: 20, rect: rect, layer: 0)
        XCTAssertNil(ElementPrivacyTracker.selectableWindow(at: CGPoint(x: 150, y: 150), windows: [own, other], ownPID: 10))
        XCTAssertEqual(ElementPrivacyTracker.selectableWindow(at: CGPoint(x: 150, y: 150), windows: [other], ownPID: 10)?.pid, 20)
    }
    func testFloatingControlsCannotBeSelectedThrough() {
        let rect = CGRect(x: 100, y: 100, width: 200, height: 100)
        let controls = ElementPrivacyTracker.Window(id: 1, pid: 10, rect: rect, layer: 3)
        let other = ElementPrivacyTracker.Window(id: 2, pid: 20, rect: rect, layer: 0)
        XCTAssertNil(ElementPrivacyTracker.selectableWindow(at: CGPoint(x: 150, y: 150), windows: [controls, other], ownPID: 10))
    }

    func testDifferentWindowCoveringElementLeavesNoBlurOnItsPixels() {
        let target = CGRect(x: 200, y: 200, width: 200, height: 100)
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        XCTAssertTrue(ElementPrivacyGeometry.visibleRects(target, clip: screen, covering: [screen]).isEmpty)
        XCTAssertEqual(ElementPrivacyGeometry.visibleRects(target, clip: screen, covering: []), [target])
    }
    func testPartialCoverAndScrollingClipOnlyVisibleElement() {
        let target = CGRect(x: 50, y: 50, width: 200, height: 100)
        let viewport = CGRect(x: 0, y: 80, width: 500, height: 400)
        let cover = CGRect(x: 150, y: 0, width: 300, height: 500)
        XCTAssertEqual(ElementPrivacyGeometry.visibleRects(target, clip: viewport, covering: [cover]),
                       [CGRect(x: 50, y: 80, width: 100, height: 70)])
    }
    func testSecondaryDisplayNormalizationAndOutOfCaptureElement() throws {
        let capture = CGRect(x: -1920, y: -200, width: 1920, height: 1080)
        let rect = CGRect(x: -1728, y: -92, width: 384, height: 216)
        let region = try XCTUnwrap(ElementPrivacyGeometry.region(rect, capture: capture, id: "test"))
        XCTAssertEqual(region.x, 0.1, accuracy: 0.0001)
        XCTAssertEqual(region.y, 0.1, accuracy: 0.0001)
        XCTAssertEqual(region.width, 0.2, accuracy: 0.0001)
        XCTAssertNil(ElementPrivacyGeometry.region(CGRect(x: 50, y: 50, width: 20, height: 20), capture: capture, id: "outside"))
    }
}
