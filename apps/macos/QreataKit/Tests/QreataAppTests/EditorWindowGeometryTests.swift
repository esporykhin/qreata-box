import XCTest
@testable import QreataApp

final class EditorWindowGeometryTests: XCTestCase {
    func testFillsAVisibleFrameMinusTheMargin() {
        // 1440x900 desktop minus menu bar — the user's actual screen, where a fixed
        // 1100x720 window left the layout clipped.
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let rect = EditorWindowGeometry.contentRect(forVisibleFrame: visible)
        XCTAssertEqual(rect.width, 1440 - 48)
        XCTAssertEqual(rect.height, 875 - 48)
    }

    func testCapsAtIdealMaximumOnALargeDisplay() {
        let rect = EditorWindowGeometry.contentRect(forVisibleFrame: CGRect(x: 0, y: 0, width: 5120, height: 2880))
        XCTAssertEqual(rect.size, EditorWindowGeometry.idealMaximum)
    }

    func testNeverShrinksBelowTheLayoutMinimum() {
        let rect = EditorWindowGeometry.contentRect(forVisibleFrame: CGRect(x: 0, y: 0, width: 800, height: 500))
        XCTAssertEqual(rect.size, EditorWindowGeometry.minimumSize)
    }

    func testIsCenteredInTheVisibleFrame() {
        let visible = CGRect(x: 100, y: 50, width: 2000, height: 1400)
        let rect = EditorWindowGeometry.contentRect(forVisibleFrame: visible)
        XCTAssertEqual(rect.midX, visible.midX, accuracy: 0.001)
        XCTAssertEqual(rect.midY, visible.midY, accuracy: 0.001)
    }
}
