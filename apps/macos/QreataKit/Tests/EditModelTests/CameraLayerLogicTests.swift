import XCTest
@testable import EditModel

final class CameraLayerLogicTests: XCTestCase {
    let layer = CameraLayer(enabled: true, shape: .circle, x: 90, y: 90, size: 20,
                            hiddenRanges: [TimeRange(start: 2, end: 4)])

    func testVisibility() {
        XCTAssertTrue(CameraLayerLogic.isVisible(layer, atSource: 1))
        XCTAssertFalse(CameraLayerLogic.isVisible(layer, atSource: 3))
        XCTAssertFalse(CameraLayerLogic.isVisible(layer, atSource: 2)) // граница
        XCTAssertFalse(CameraLayerLogic.isVisible(nil, atSource: 1))
        var off = layer; off.enabled = false
        XCTAssertFalse(CameraLayerLogic.isVisible(off, atSource: 1))
    }

    func testClamp() {
        var bad = layer; bad.x = 150; bad.size = 2
        let out = CameraLayerLogic.clamp(bad)
        XCTAssertEqual(out.x, 100)
        XCTAssertEqual(out.size, 5)
    }

    func testToggleHiddenAddsAndRemoves() {
        let added = CameraLayerLogic.toggleHidden(layer, range: TimeRange(start: 6, end: 8))
        XCTAssertEqual(added.hiddenRanges.map(\.start), [2, 6])
        let removed = CameraLayerLogic.toggleHidden(layer, range: TimeRange(start: 3, end: 5))
        XCTAssertEqual(removed.hiddenRanges, [])
    }
}
