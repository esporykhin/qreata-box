import XCTest
import EditModel
@testable import QreataApp

final class FilmstripPlanTests: XCTestCase {
    // MARK: - Basic slot layout

    func testSlicesSingleSegmentIntoFixedWidthSlots() {
        // 100pt-wide track, no cuts (source == edited), thumb width 25pt -> 4 slots.
        let segs = [EditSegment(id: "a", start: 0, end: 10)]
        let geo = TimelineGeometry(editedDuration: 10, width: 100)
        let strips = FilmstripPlan.thumbnails(segments: segs, geometry: geo, trackHeight: 30,
                                              thumbWidth: 25, leadIn: 0)

        XCTAssertEqual(strips.count, 1)
        XCTAssertEqual(strips[0].segmentID, "a")
        XCTAssertEqual(strips[0].thumbnails.count, 4)
        XCTAssertEqual(strips[0].thumbnails.map(\.x), [0, 25, 50, 75])
        XCTAssertEqual(strips[0].thumbnails.map(\.width), [25, 25, 25, 25])
        // Sample point is each slot's midpoint -> fileTime = midpoint's edited time (== source here).
        XCTAssertEqual(strips[0].thumbnails.map(\.fileTime), [1.25, 3.75, 6.25, 8.75])
    }

    func testLastSlotIsClippedToSegmentWidthWhenNotEvenlyDivisible() {
        // 100pt wide, thumb width 30 -> slots at 0,30,60,90; last is clipped to width 10.
        let segs = [EditSegment(id: "a", start: 0, end: 10)]
        let geo = TimelineGeometry(editedDuration: 10, width: 100)
        let strips = FilmstripPlan.thumbnails(segments: segs, geometry: geo, trackHeight: 30,
                                              thumbWidth: 30, leadIn: 0)

        XCTAssertEqual(strips[0].thumbnails.count, 4)
        XCTAssertEqual(strips[0].thumbnails.map(\.width), [30, 30, 30, 10])
        XCTAssertEqual(strips[0].thumbnails.last?.x, 90)
    }

    func testProducesAtLeastOneSlotForANarrowSegment() {
        // Segment rect (20pt) is narrower than a single thumb (30pt) -> exactly one clipped slot.
        let segs = [EditSegment(id: "a", start: 0, end: 2), EditSegment(id: "b", start: 2, end: 10)]
        let geo = TimelineGeometry(editedDuration: 10, width: 100)
        let strips = FilmstripPlan.thumbnails(segments: segs, geometry: geo, trackHeight: 30,
                                              thumbWidth: 30, leadIn: 0)

        XCTAssertEqual(strips[0].thumbnails.count, 1)
        XCTAssertEqual(strips[0].thumbnails[0].width, 20)
    }

    // MARK: - Segment-relative sampling (each strip maps through its OWN segment)

    func testEachSegmentsSlotsMapThroughItsOwnSourceRangeAfterACut() {
        // segments [0,4] (source) and [10,14] (source), edited scale is [0,4] then [4,8].
        // The cut removes [4,10) from source time entirely.
        let segs = [EditSegment(id: "a", start: 0, end: 4), EditSegment(id: "b", start: 10, end: 14)]
        let geo = TimelineGeometry(editedDuration: 8, width: 80)
        let strips = FilmstripPlan.thumbnails(segments: segs, geometry: geo, trackHeight: 30,
                                              thumbWidth: 40, leadIn: 0)

        XCTAssertEqual(strips.count, 2)
        // Segment "a": edited [0,40)px -> one slot, midpoint x=20 -> edited time 2 -> source time 2.
        XCTAssertEqual(strips[0].segmentID, "a")
        XCTAssertEqual(strips[0].thumbnails.map(\.fileTime), [2])
        // Segment "b": edited [40,80)px -> one slot, midpoint x=60 -> edited time 6, which is
        // 2s into segment b's edited span (starts at edited 4) -> source time 10 + 2 = 12,
        // NOT 6 (what naive whole-timeline source mapping would have given for a segment
        // starting elsewhere) and NOT bleeding into segment "a"'s source range.
        XCTAssertEqual(strips[1].segmentID, "b")
        XCTAssertEqual(strips[1].thumbnails.map(\.fileTime), [12])
    }

    // MARK: - leadIn shift (session/source time -> screen.mp4 file time)

    func testFileTimeIsShiftedByLeadIn() {
        let segs = [EditSegment(id: "a", start: 0, end: 10)]
        let geo = TimelineGeometry(editedDuration: 10, width: 40)
        let strips = FilmstripPlan.thumbnails(segments: segs, geometry: geo, trackHeight: 30,
                                              thumbWidth: 40, leadIn: 1.5)
        XCTAssertEqual(strips[0].thumbnails.map(\.fileTime), [1.5 + 5])
    }

    func testNegativeLeadInClampsFileTimeToZero() {
        // A single narrow slot whose source time (0.5) plus a large negative leadIn would
        // go negative — the resulting file time must clamp to 0, same as `PlayerController`.
        let segs = [EditSegment(id: "a", start: 0, end: 1)]
        let geo = TimelineGeometry(editedDuration: 1, width: 10)
        let strips = FilmstripPlan.thumbnails(segments: segs, geometry: geo, trackHeight: 30,
                                              thumbWidth: 10, leadIn: -5)
        XCTAssertEqual(strips[0].thumbnails.map(\.fileTime), [0])
    }

    // MARK: - Degenerate inputs

    func testZeroThumbWidthProducesEmptySlotsButKeepsOneStripPerSegment() {
        let segs = [EditSegment(id: "a", start: 0, end: 4), EditSegment(id: "b", start: 4, end: 8)]
        let geo = TimelineGeometry(editedDuration: 8, width: 80)
        let strips = FilmstripPlan.thumbnails(segments: segs, geometry: geo, trackHeight: 30,
                                              thumbWidth: 0, leadIn: 0)
        XCTAssertEqual(strips.map(\.segmentID), ["a", "b"])
        XCTAssertTrue(strips.allSatisfy { $0.thumbnails.isEmpty })
    }

    func testDegenerateGeometryProducesEmptySlotsButKeepsOneStripPerSegment() {
        let segs = [EditSegment(id: "a", start: 0, end: 4)]
        let geo = TimelineGeometry(editedDuration: 0, width: 80)
        let strips = FilmstripPlan.thumbnails(segments: segs, geometry: geo, trackHeight: 30,
                                              thumbWidth: 20, leadIn: 0)
        XCTAssertEqual(strips.count, 1)
        XCTAssertEqual(strips[0].segmentID, "a")
        XCTAssertTrue(strips[0].thumbnails.isEmpty)
    }

    func testEmptySegmentListProducesEmptyResult() {
        let geo = TimelineGeometry(editedDuration: 10, width: 80)
        let strips = FilmstripPlan.thumbnails(segments: [], geometry: geo, trackHeight: 30,
                                              thumbWidth: 20, leadIn: 0)
        XCTAssertTrue(strips.isEmpty)
    }
}
