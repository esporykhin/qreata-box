import XCTest
import EditModel
@testable import QreataApp

final class TimelineGeometryTests: XCTestCase {
    // MARK: - x <-> editedTime mapping

    func testXForEditedMapsProportionally() {
        let geo = TimelineGeometry(editedDuration: 10, width: 100)
        XCTAssertEqual(geo.x(forEdited: 0), 0)
        XCTAssertEqual(geo.x(forEdited: 5), 50)
        XCTAssertEqual(geo.x(forEdited: 10), 100)
    }

    func testXForEditedClampsToDurationRange() {
        let geo = TimelineGeometry(editedDuration: 10, width: 100)
        XCTAssertEqual(geo.x(forEdited: -5), 0)
        XCTAssertEqual(geo.x(forEdited: 99), 100)
    }

    func testEditedTimeForXMapsProportionally() {
        let geo = TimelineGeometry(editedDuration: 10, width: 100)
        XCTAssertEqual(geo.editedTime(forX: 0), 0)
        XCTAssertEqual(geo.editedTime(forX: 50), 5)
        XCTAssertEqual(geo.editedTime(forX: 100), 10)
    }

    func testEditedTimeForXClampsToWidthRange() {
        let geo = TimelineGeometry(editedDuration: 10, width: 100)
        XCTAssertEqual(geo.editedTime(forX: -20), 0)
        XCTAssertEqual(geo.editedTime(forX: 500), 10)
    }

    // MARK: - Zero-duration / zero-width safety

    func testXForEditedIsZeroWhenDurationIsZero() {
        let geo = TimelineGeometry(editedDuration: 0, width: 100)
        XCTAssertEqual(geo.x(forEdited: 5), 0)
    }

    func testXForEditedIsZeroWhenWidthIsZero() {
        let geo = TimelineGeometry(editedDuration: 10, width: 0)
        XCTAssertEqual(geo.x(forEdited: 5), 0)
    }

    func testEditedTimeForXIsZeroWhenDurationIsZero() {
        let geo = TimelineGeometry(editedDuration: 0, width: 100)
        XCTAssertEqual(geo.editedTime(forX: 50), 0)
    }

    func testEditedTimeForXIsZeroWhenWidthIsZero() {
        let geo = TimelineGeometry(editedDuration: 10, width: 0)
        XCTAssertEqual(geo.editedTime(forX: 50), 0)
    }

    func testSegmentRectsEmptyWhenDurationOrWidthIsZero() {
        let segs = [EditSegment(id: "a", start: 0, end: 5)]
        XCTAssertEqual(TimelineGeometry(editedDuration: 0, width: 100).segmentRects(segments: segs, height: 20).count, 0)
        XCTAssertEqual(TimelineGeometry(editedDuration: 10, width: 0).segmentRects(segments: segs, height: 20).count, 0)
    }

    func testZoomBadgeRectsEmptyWhenDurationOrWidthIsZero() {
        let segs = [EditSegment(id: "a", start: 0, end: 5)]
        let regions = [ZoomRegion(id: "z1", startTime: 1, endTime: 2, zoom: 2, x: 50, y: 50, easeIn: 0.2, easeOut: 0.2)]
        XCTAssertEqual(TimelineGeometry(editedDuration: 0, width: 100).zoomBadgeRects(regions: regions, segments: segs, height: 10).count, 0)
        XCTAssertEqual(TimelineGeometry(editedDuration: 5, width: 0).zoomBadgeRects(regions: regions, segments: segs, height: 10).count, 0)
    }

    // MARK: - segmentRects

    func testSegmentRectsLaysOutTwoSegmentsSequentially() {
        // source segments [0,4] and [6,10] -> edited scale: [0,4] then [4,8], total edited duration 8
        let segs = [EditSegment(id: "a", start: 0, end: 4),
                    EditSegment(id: "b", start: 6, end: 10)]
        let geo = TimelineGeometry(editedDuration: 8, width: 80)
        let rects = geo.segmentRects(segments: segs, height: 30)

        XCTAssertEqual(rects.count, 2)
        XCTAssertEqual(rects[0].id, "a")
        XCTAssertEqual(rects[0].rect, CGRect(x: 0, y: 0, width: 40, height: 30))
        XCTAssertEqual(rects[1].id, "b")
        XCTAssertEqual(rects[1].rect, CGRect(x: 40, y: 0, width: 40, height: 30))
    }

    // MARK: - zoomBadgeRects

    func testZoomBadgeRectsConvertsSourceRangeToEditedCoordinates() {
        // single segment [0,10] -> edited == source, no cuts.
        let segs = [EditSegment(id: "a", start: 0, end: 10)]
        let regions = [ZoomRegion(id: "z1", startTime: 2, endTime: 4, zoom: 2, x: 50, y: 50, easeIn: 0.2, easeOut: 0.2)]
        let geo = TimelineGeometry(editedDuration: 10, width: 100)
        let rects = geo.zoomBadgeRects(regions: regions, segments: segs, height: 10)

        XCTAssertEqual(rects.count, 1)
        XCTAssertEqual(rects[0].id, "z1")
        XCTAssertEqual(rects[0].rect, CGRect(x: 20, y: 0, width: 20, height: 10))
    }

    func testZoomBadgeRectsFiltersOutRegionFullyInsideACut() {
        // segments [0,4] and [6,10]: the cut is (4,6). A region fully inside the cut
        // maps to a single edited point (start == end) and must be excluded.
        let segs = [EditSegment(id: "a", start: 0, end: 4),
                    EditSegment(id: "b", start: 6, end: 10)]
        let regions = [ZoomRegion(id: "cut", startTime: 4.5, endTime: 5.5, zoom: 2, x: 50, y: 50, easeIn: 0.2, easeOut: 0.2),
                       ZoomRegion(id: "visible", startTime: 7, endTime: 9, zoom: 2, x: 50, y: 50, easeIn: 0.2, easeOut: 0.2)]
        let geo = TimelineGeometry(editedDuration: 8, width: 80)
        let rects = geo.zoomBadgeRects(regions: regions, segments: segs, height: 10)

        XCTAssertEqual(rects.count, 1)
        XCTAssertEqual(rects[0].id, "visible")
        // source [7,9] -> edited [5,7] (4s of segment "a" plus 1s/3s into "b") -> x 50/70.
        XCTAssertEqual(rects[0].rect, CGRect(x: 50, y: 0, width: 20, height: 10))
    }

    func testZoomBadgeRectsClipsRegionPartiallyOverlappingACut() {
        // segments [0,4] and [6,10]: the cut is (4,6). Region source [3,5] straddles the
        // cut, so only its [3,4] slice survives in edited time; the [4,5] half falls in
        // the cut and both source times collapse to the same edited point (4). The badge
        // must reflect just the surviving [3,4] slice, with a non-negative clipped width.
        let segs = [EditSegment(id: "a", start: 0, end: 4),
                    EditSegment(id: "b", start: 6, end: 10)]
        let regions = [ZoomRegion(id: "straddle", startTime: 3, endTime: 5, zoom: 2, x: 50, y: 50, easeIn: 0.2, easeOut: 0.2)]
        let geo = TimelineGeometry(editedDuration: 8, width: 80)
        let rects = geo.zoomBadgeRects(regions: regions, segments: segs, height: 10)

        XCTAssertEqual(rects.count, 1)
        XCTAssertEqual(rects[0].id, "straddle")
        // source 3 -> edited 3 -> x 30; source 5 -> edited 4 (start of "b") -> x 40.
        XCTAssertEqual(rects[0].rect, CGRect(x: 30, y: 0, width: 10, height: 10))
        XCTAssertGreaterThanOrEqual(rects[0].rect.width, 0)
    }
}
