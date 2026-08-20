import XCTest
@testable import EditModel

final class CutMarkerPlanTests: XCTestCase {
    func testNoCutsReturnsEmpty() {
        let segments = [EditSegment(id: "s1", start: 0, end: 10)]
        XCTAssertEqual(CutMarkerPlan.markers(segments: segments, sourceDuration: 10), [])
    }

    func testMiddleGapProducesMarkerAtEditedBoundary() {
        // s1: source [0,4) → edited [0,4); gap [4,6) removed; s2: source [6,10) → edited [4,8).
        let segments = [
            EditSegment(id: "s1", start: 0, end: 4),
            EditSegment(id: "s2", start: 6, end: 10)
        ]
        let markers = CutMarkerPlan.markers(segments: segments, sourceDuration: 10)
        XCTAssertEqual(markers, [CutMarker(editedTime: 4, removedSeconds: 2)])
    }

    func testLeadingTrimProducesMarkerAtEditedZero() {
        let segments = [EditSegment(id: "s1", start: 3, end: 10)]
        let markers = CutMarkerPlan.markers(segments: segments, sourceDuration: 10)
        XCTAssertEqual(markers, [CutMarker(editedTime: 0, removedSeconds: 3)])
    }

    func testTrailingTrimProducesMarkerAtEditedEnd() {
        let segments = [EditSegment(id: "s1", start: 0, end: 7)]
        let markers = CutMarkerPlan.markers(segments: segments, sourceDuration: 10)
        XCTAssertEqual(markers, [CutMarker(editedTime: 7, removedSeconds: 3)])
    }

    func testLeadingMiddleAndTrailingCombine() {
        let segments = [
            EditSegment(id: "s1", start: 2, end: 5),
            EditSegment(id: "s2", start: 8, end: 9)
        ]
        // Leading trim: 2s. Middle gap [5,8): 3s at edited 3. Trailing trim (sourceDuration
        // 12 vs last.end 9): 3s at edited 4.
        let markers = CutMarkerPlan.markers(segments: segments, sourceDuration: 12)
        XCTAssertEqual(markers, [
            CutMarker(editedTime: 0, removedSeconds: 2),
            CutMarker(editedTime: 3, removedSeconds: 3),
            CutMarker(editedTime: 4, removedSeconds: 3)
        ])
    }

    func testEmptySegmentsReturnsEmpty() {
        XCTAssertEqual(CutMarkerPlan.markers(segments: [], sourceDuration: 10), [])
    }

    func testNegligibleGapIsIgnored() {
        // Sub-millisecond "gap" is floating-point noise, not a real cut.
        let segments = [
            EditSegment(id: "s1", start: 0, end: 4),
            EditSegment(id: "s2", start: 4.0000001, end: 8)
        ]
        XCTAssertEqual(CutMarkerPlan.markers(segments: segments, sourceDuration: 8.0000001), [])
    }

    // MARK: - label

    func testLabelFormatsRuComma() {
        XCTAssertEqual(CutMarkerPlan.label(removedSeconds: 1.5), "\u{2212}1,5с")
    }

    func testLabelRoundsToOneDecimal() {
        XCTAssertEqual(CutMarkerPlan.label(removedSeconds: 2.049), "\u{2212}2,0с")
        XCTAssertEqual(CutMarkerPlan.label(removedSeconds: 0.06), "\u{2212}0,1с")
    }
}
