import XCTest
@testable import EditModel

final class ZoomDragMathTests: XCTestCase {
    /// Single segment covering the whole timeline — edited time == source time 1:1, so
    /// this isolates "does move preserve duration" from any cut-conversion behavior.
    private let identitySegments = [EditSegment(id: "a", start: 0, end: 100)]

    func testMovePreservesDuration() {
        let (start, end) = ZoomDragMath.move(startTime: 10, endTime: 15, deltaEditedSeconds: 3,
                                             segments: identitySegments)
        XCTAssertEqual(start, 13)
        XCTAssertEqual(end, 18)
        XCTAssertEqual(end - start, 5, "duration must be unchanged by a move")
    }

    func testMoveClampsStartAtZeroAndKeepsDurationAtTheClamp() {
        let (start, end) = ZoomDragMath.move(startTime: 2, endTime: 5, deltaEditedSeconds: -10,
                                             segments: identitySegments)
        XCTAssertEqual(start, 0)
        XCTAssertEqual(end, 3, "end must move with the clamped start so duration (3) is still preserved")
    }

    func testResizeStartClampsAtMinDuration() {
        let (start, end) = ZoomDragMath.resizeStart(startTime: 10, endTime: 12, deltaEditedSeconds: 5,
                                                     segments: identitySegments, minDuration: 0.5)
        XCTAssertEqual(start, 11.5, "dragging the start edge past end - minDuration must clamp there")
        XCTAssertEqual(end, 12, "end must not move")
    }

    func testResizeStartClampsAtZero() {
        let (start, end) = ZoomDragMath.resizeStart(startTime: 1, endTime: 20, deltaEditedSeconds: -5,
                                                     segments: identitySegments)
        XCTAssertEqual(start, 0)
        XCTAssertEqual(end, 20)
    }

    func testResizeEndClampsAtMinDuration() {
        let (start, end) = ZoomDragMath.resizeEnd(startTime: 10, endTime: 12, deltaEditedSeconds: -5,
                                                   segments: identitySegments, minDuration: 0.5)
        XCTAssertEqual(start, 10, "start must not move")
        XCTAssertEqual(end, 10.5, "dragging the end edge past start + minDuration must clamp there")
    }

    /// The core case the brief called out explicitly: an edited-time delta must be
    /// converted to a source-time shift by walking through the *current* cuts, not by
    /// naively adding the delta to the source value.
    ///
    /// Segments: `a` = source 0...5 (edited 0...5), `b` = source 10...15 (edited 5...10) —
    /// a 5-second cut removed between them. A region starting at source 12 (2s into `b`,
    /// edited time 7) shifted by -3 edited seconds lands at edited time 4 — inside `a` —
    /// which is source time 4. A naive `12 - 3 = 9` would be wrong: source time 9 doesn't
    /// exist in the edited timeline at all (it's inside the cut gap).
    func testSourceTimeAfterEditedDelta_convertsCorrectlyAcrossACut() {
        let segments = [EditSegment(id: "a", start: 0, end: 5), EditSegment(id: "b", start: 10, end: 15)]

        let shifted = ZoomDragMath.sourceTime(afterEditedDelta: -3, fromSource: 12, segments: segments)

        XCTAssertEqual(shifted, 4, accuracy: 0.0001)
        XCTAssertNotEqual(shifted, 12 - 3, "must not be the naive (cut-unaware) subtraction")
    }

    /// Same cut-crossing scenario, exercised through `move` end-to-end: moving a region
    /// that starts inside `b` back across the cut into `a` must still preserve its
    /// duration in *source* time.
    func testMove_acrossACut_preservesDurationAndConvertsCorrectly() {
        let segments = [EditSegment(id: "a", start: 0, end: 5), EditSegment(id: "b", start: 10, end: 15)]

        let (start, end) = ZoomDragMath.move(startTime: 12, endTime: 14, deltaEditedSeconds: -3,
                                             segments: segments)

        XCTAssertEqual(start, 4, accuracy: 0.0001)
        XCTAssertEqual(end - start, 2, "duration (2s) must survive crossing the cut")
    }

    /// Resizing an edge across a cut resolves through the same segment-aware conversion —
    /// dragging `endTime` from inside `a` (edited 3) forward by 4 edited seconds crosses
    /// the cut into `b`: edited 7 → source 12 (2s into `b`), not the naive `3 + 4 = 7`.
    func testResizeEnd_acrossACut_convertsCorrectly() {
        let segments = [EditSegment(id: "a", start: 0, end: 5), EditSegment(id: "b", start: 10, end: 15)]

        let (start, end) = ZoomDragMath.resizeEnd(startTime: 1, endTime: 3, deltaEditedSeconds: 4,
                                                   segments: segments)

        XCTAssertEqual(start, 1)
        XCTAssertEqual(end, 12, accuracy: 0.0001)
    }
}
