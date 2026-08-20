import XCTest
@testable import EditModel

final class CleanupPlannerTests: XCTestCase {
    func testEmptyInputsReturnEmpty() {
        XCTAssertEqual(CleanupPlanner.remaining(ranges: [], segments: [seg(0, 10)]), [])
        XCTAssertEqual(CleanupPlanner.remaining(ranges: [range(1, 2)], segments: []), [])
    }

    func testRangeFullyInsideASingleSegmentPassesThroughUnchanged() {
        let result = CleanupPlanner.remaining(ranges: [range(2, 4)], segments: [seg(0, 10)])
        XCTAssertEqual(result, [range(2, 4)])
    }

    func testRangeEntirelyInAnAlreadyRemovedGapDropsOut() {
        // Segments [0,2) and [6,10) mean [2,6) was already cut — a candidate range fully
        // inside that gap no longer overlaps anything kept.
        let result = CleanupPlanner.remaining(ranges: [range(3, 5)], segments: [seg(0, 2), seg(6, 10)])
        XCTAssertTrue(result.isEmpty)
    }

    func testRangeStraddlingACutBoundaryIsSplitIntoSurvivingPieces() {
        let result = CleanupPlanner.remaining(ranges: [range(1, 7)], segments: [seg(0, 2), seg(6, 10)])
        XCTAssertEqual(result, [range(1, 2), range(6, 7)])
    }

    func testMultipleRangesEachClipIndependently() {
        let result = CleanupPlanner.remaining(
            ranges: [range(0, 1), range(3, 5), range(9, 11)],
            segments: [seg(0, 4), seg(8, 10)]
        )
        XCTAssertEqual(result, [range(0, 1), range(3, 4), range(9, 10)])
    }

    func testDegenerateRangeIsIgnored() {
        let result = CleanupPlanner.remaining(ranges: [range(5, 5), range(6, 4)], segments: [seg(0, 10)])
        XCTAssertTrue(result.isEmpty)
    }

    func testResultIsSortedByStart() {
        let result = CleanupPlanner.remaining(
            ranges: [range(8, 9), range(1, 2)],
            segments: [seg(0, 10)]
        )
        XCTAssertEqual(result, [range(1, 2), range(8, 9)])
    }

    // MARK: - survivingCount

    func testSurvivingCountCountsOnePerRangeNotPerMergedFragment() {
        // Two adjacent candidate ranges that would merge/touch if flattened via
        // `remaining` still count as 2 surviving candidates each, not 1.
        let count = CleanupPlanner.survivingCount(
            ranges: [range(1, 2), range(2, 3)],
            segments: [seg(0, 10)]
        )
        XCTAssertEqual(count, 2)
    }

    func testSurvivingCountExcludesRangesFullyInAnAlreadyRemovedGap() {
        let count = CleanupPlanner.survivingCount(
            ranges: [range(3, 4), range(0, 1)],
            segments: [seg(0, 2), seg(6, 10)]
        )
        XCTAssertEqual(count, 1)
    }

    func testSurvivingCountCountsAPartiallyClippedRangeOnce() {
        // A range straddling a cut boundary still has *some* surviving span, so it
        // counts as 1 candidate even though `remaining` would split it into 2 pieces.
        let count = CleanupPlanner.survivingCount(
            ranges: [range(1, 7)],
            segments: [seg(0, 2), seg(6, 10)]
        )
        XCTAssertEqual(count, 1)
    }

    private func seg(_ start: Double, _ end: Double) -> EditSegment {
        EditSegment(id: "\(start)-\(end)", start: start, end: end)
    }

    private func range(_ start: Double, _ end: Double) -> TimeRange {
        TimeRange(start: start, end: end)
    }
}
