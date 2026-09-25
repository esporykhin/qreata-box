import XCTest
@testable import EditModel

final class SegmentOperationsTests: XCTestCase {
    let segs = [EditSegment(id: "a", start: 1, end: 3),
                EditSegment(id: "b", start: 5, end: 6)]

    func testSplitMiddle() {
        let out = SegmentOperations.split(segs, atEdited: 1.0, newId: { "n" })
        XCTAssertEqual(out, [EditSegment(id: "a", start: 1, end: 2),
                             EditSegment(id: "n", start: 2, end: 3),
                             EditSegment(id: "b", start: 5, end: 6)])
    }

    func testCutAndSplitPreserveSegmentSpeedAndMute() {
        let original = EditSegment(id: "fast", start: 0, end: 6, speed: 2, muted: true)
        let split = SegmentOperations.split([original], atEdited: 1, newId: { "other" })
        XCTAssertEqual(split?.map(\.speed), [2, 2])
        XCTAssertEqual(split?.map(\.muted), [true, true])
        let cut = SegmentOperations.removing([TimeRange(start: 2, end: 3)], from: [original],
                                             newId: { "other" })
        XCTAssertEqual(cut?.map(\.speed), [2, 2])
        XCTAssertEqual(cut?.map(\.muted), [true, true])
    }

    func testSplitTooCloseToEdgeReturnsNil() {
        XCTAssertNil(SegmentOperations.split(segs, atEdited: 0.2, newId: { "n" }))  // левая часть 0.2 < 0.5
        XCTAssertNil(SegmentOperations.split(segs, atEdited: 1.8, newId: { "n" }))  // правая часть 0.2
    }

    func testDelete() {
        XCTAssertEqual(SegmentOperations.delete(segs, id: "a"),
                       [EditSegment(id: "b", start: 5, end: 6)])
        XCTAssertNil(SegmentOperations.delete(segs, id: "missing"))
        XCTAssertNil(SegmentOperations.delete([segs[0]], id: "a"))  // последний нельзя
    }

    func testTrimValid() {
        let out = SegmentOperations.trim(segs, id: "a", newStart: 0.5, newEnd: 3.5)
        XCTAssertEqual(out?.first, EditSegment(id: "a", start: 0.5, end: 3.5))
    }

    func testTrimInvalid() {
        XCTAssertNil(SegmentOperations.trim(segs, id: "a", newStart: 2.8, newEnd: 3))    // < 0.5
        XCTAssertNil(SegmentOperations.trim(segs, id: "a", newStart: 1, newEnd: 5.5))    // залез на "b"
        XCTAssertNil(SegmentOperations.trim(segs, id: "b", newStart: 2.5, newEnd: 6))    // залез на "a"
        XCTAssertNil(SegmentOperations.trim(segs, id: "a", newStart: -1, newEnd: 3))     // < 0
        XCTAssertNil(SegmentOperations.trim(segs, id: "zzz", newStart: 1, newEnd: 2))    // нет id
    }

    func testRemovingRangeSplitsSegmentAndAssignsFreshID() {
        var ids = ["new"].makeIterator()
        let output = SegmentOperations.removing(
            [TimeRange(start: 2, end: 3)],
            from: [EditSegment(id: "original", start: 0, end: 5)],
            newId: { ids.next() ?? "fallback" }
        )

        XCTAssertEqual(output, [
            EditSegment(id: "original", start: 0, end: 2),
            EditSegment(id: "new", start: 3, end: 5)
        ])
    }

    func testRemovingMergesOverlappingCutsAndDropsTinyFragments() {
        let output = SegmentOperations.removing(
            [TimeRange(start: 1, end: 2.2), TimeRange(start: 2, end: 3.8)],
            from: [EditSegment(id: "a", start: 0, end: 4)],
            newId: { "unused" }
        )

        XCTAssertEqual(output, [EditSegment(id: "a", start: 0, end: 1)])
    }

    func testRemovingAcrossExistingSegmentsPreservesSourceGaps() {
        let output = SegmentOperations.removing(
            [TimeRange(start: 2, end: 6)],
            from: [
                EditSegment(id: "a", start: 0, end: 3),
                EditSegment(id: "b", start: 5, end: 8)
            ],
            newId: { "unused" }
        )

        XCTAssertEqual(output, [
            EditSegment(id: "a", start: 0, end: 2),
            EditSegment(id: "b", start: 6, end: 8)
        ])
    }

    func testRemovingInvalidOrNonIntersectingRangesIsNoOp() {
        XCTAssertNil(SegmentOperations.removing(
            [TimeRange(start: 5, end: 4), TimeRange(start: 10, end: 11)],
            from: segs,
            newId: { "unused" }
        ))
    }

    func testRemovingEverythingIsRejected() {
        XCTAssertNil(SegmentOperations.removing(
            [TimeRange(start: 0, end: 10)],
            from: segs,
            newId: { "unused" }
        ))
    }
}
