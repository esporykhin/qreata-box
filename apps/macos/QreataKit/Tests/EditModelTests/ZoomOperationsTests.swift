import XCTest
@testable import EditModel

final class ZoomOperationsTests: XCTestCase {
    let regions = [ZoomRegion(id: "z1", startTime: 1, endTime: 3, zoom: 2,
                              x: 50, y: 50, easeIn: 0.5, easeOut: 0.5)]

    func testAddSortedNoOverlap() {
        let out = ZoomOperations.add(regions, startTime: 4, endTime: 6, x: 10, y: 20, id: "z2")
        XCTAssertEqual(out?.map(\.id), ["z1", "z2"])
        let out2 = ZoomOperations.add(regions, startTime: 0, endTime: 0.9, x: 0, y: 0, id: "z0")
        XCTAssertEqual(out2?.map(\.id), ["z0", "z1"])
    }

    func testAddRejectsOverlapAndShort() {
        XCTAssertNil(ZoomOperations.add(regions, startTime: 2, endTime: 5, x: 0, y: 0, id: "n"))
        XCTAssertNil(ZoomOperations.add(regions, startTime: 4, endTime: 4.2, x: 0, y: 0, id: "n"))
    }

    func testUpdateClampsValues() {
        let out = ZoomOperations.update(regions, id: "z1") { $0.zoom = 99; $0.x = -5 }
        XCTAssertEqual(out?.first?.zoom, 4.0)
        XCTAssertEqual(out?.first?.x, 0)
    }

    func testUpdateRejectsBadTimes() {
        XCTAssertNil(ZoomOperations.update(regions, id: "z1") { $0.endTime = 1.2 }) // < 0.5
        XCTAssertNil(ZoomOperations.update(regions, id: "nope") { _ in })
    }

    func testRemove() {
        XCTAssertEqual(ZoomOperations.remove(regions, id: "z1"), [])
        XCTAssertEqual(ZoomOperations.remove(regions, id: "nope"), regions)
    }
}
