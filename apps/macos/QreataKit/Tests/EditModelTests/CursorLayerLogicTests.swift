import XCTest
@testable import EditModel

final class CursorLayerLogicTests: XCTestCase {
    func testClampBoundsSize() {
        let tooSmall = CursorLayerLogic.clamp(CursorLayer(size: 0.1))
        XCTAssertEqual(tooSmall.size, 0.5)

        let tooBig = CursorLayerLogic.clamp(CursorLayer(size: 5))
        XCTAssertEqual(tooBig.size, 2.5)

        let inRange = CursorLayerLogic.clamp(CursorLayer(size: 1.5))
        XCTAssertEqual(inRange.size, 1.5)
    }

    func testClampPreservesOtherFields() {
        let clamped = CursorLayerLogic.clamp(CursorLayer(enabled: false, size: 10, clickHighlight: false))
        XCTAssertFalse(clamped.enabled)
        XCTAssertFalse(clamped.clickHighlight)
    }

    // MARK: - effective(_:)

    func testEffectiveFallsBackToEnabledDefaultWhenNil() {
        let effective = CursorLayerLogic.effective(nil)
        XCTAssertTrue(effective.enabled)
        XCTAssertEqual(effective.size, 1.0)
        XCTAssertTrue(effective.clickHighlight)
    }

    func testEffectivePassesThroughAnExplicitLayerUnchanged() {
        let explicit = CursorLayer(enabled: false, size: 2.0, clickHighlight: false)
        XCTAssertEqual(CursorLayerLogic.effective(explicit), explicit)
    }
}
