import XCTest
@testable import EditModel

final class ZoomInterpolationTests: XCTestCase {
    // регион 2–6 c, zoom 3, focus (80,20), easeIn 0.5 → ramp 0.5c, easeOut 1.0 → ramp 1.0c
    let regions = [ZoomRegion(id: "z", startTime: 2, endTime: 6, zoom: 3,
                              x: 80, y: 20, easeIn: 0.5, easeOut: 1.0)]

    func testOutsideRegionIsIdentity() {
        XCTAssertEqual(ZoomInterpolation.transform(at: 0, regions: regions),
                       ZoomTransform(scale: 1, focusX: 50, focusY: 50))
        XCTAssertEqual(ZoomInterpolation.transform(at: 6.01, regions: regions).scale, 1)
    }

    func testPlateauIsFullZoom() {
        let t = ZoomInterpolation.transform(at: 4, regions: regions) // после ramp-in, до ramp-out
        XCTAssertEqual(t.scale, 3, accuracy: 1e-9)
        XCTAssertEqual(t.focusX, 80, accuracy: 1e-9)
        XCTAssertEqual(t.focusY, 20, accuracy: 1e-9)
    }

    func testRampInMidpoint() {
        // середина ramp-in (2.25c): smoothstep(0.5)=0.5 → scale 1 + (3-1)*0.5 = 2
        let t = ZoomInterpolation.transform(at: 2.25, regions: regions)
        XCTAssertEqual(t.scale, 2, accuracy: 1e-9)
        XCTAssertEqual(t.focusX, 65, accuracy: 1e-9) // 50 + (80-50)*0.5
    }

    func testRampOutMidpoint() {
        // ramp-out 5–6 c, середина 5.5: scale 3 → 1, на середине 2
        let t = ZoomInterpolation.transform(at: 5.5, regions: regions)
        XCTAssertEqual(t.scale, 2, accuracy: 1e-9)
    }

    func testZeroEaseIsInstant() {
        let hard = [ZoomRegion(id: "h", startTime: 1, endTime: 2, zoom: 2,
                               x: 50, y: 50, easeIn: 0, easeOut: 0)]
        XCTAssertEqual(ZoomInterpolation.transform(at: 1.0, regions: hard).scale, 2)
        XCTAssertEqual(ZoomInterpolation.transform(at: 2.0, regions: hard).scale, 2)
    }

    func testRampsShrinkProportionallyWhenRegionShort() {
        // регион 1c, easeIn 1 (1c) + easeOut 1 (1c) → делятся пропорционально: по 0.5c
        let short = [ZoomRegion(id: "s", startTime: 0, endTime: 1, zoom: 2,
                                x: 50, y: 50, easeIn: 1, easeOut: 1)]
        XCTAssertEqual(ZoomInterpolation.transform(at: 0.5, regions: short).scale, 2, accuracy: 1e-9)
    }

    func testSmoothstep() {
        XCTAssertEqual(ZoomInterpolation.smoothstep(0), 0)
        XCTAssertEqual(ZoomInterpolation.smoothstep(1), 1)
        XCTAssertEqual(ZoomInterpolation.smoothstep(0.5), 0.5, accuracy: 1e-9)
    }
}
