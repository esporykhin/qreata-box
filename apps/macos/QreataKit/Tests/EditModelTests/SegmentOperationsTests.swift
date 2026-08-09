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
}
