import XCTest
@testable import EditModel

final class ReplaceTakeSelectionTests: XCTestCase {
    private let segments = [
        EditSegment(id: "a", start: 2, end: 5),
        EditSegment(id: "b", start: 8, end: 12)
    ]

    func testResolvesEditedRangeInsideOneSegmentToSourceTime() {
        let result = ReplaceTakeSelectionResolver.resolve(
            editedRange: TimeRange(start: 3.5, end: 5.5), segments: segments)

        XCTAssertEqual(result?.segmentID, "b")
        XCTAssertEqual(result?.sourceRange, TimeRange(start: 8.5, end: 10.5))
    }

    func testRejectsRangeCrossingAnExistingCut() {
        XCTAssertNil(ReplaceTakeSelectionResolver.resolve(
            editedRange: TimeRange(start: 2.5, end: 3.5), segments: segments))
    }

    func testRejectsShortInvalidAndOutOfBoundsRanges() {
        XCTAssertNil(ReplaceTakeSelectionResolver.resolve(
            editedRange: TimeRange(start: 1, end: 1.2), segments: segments))
        XCTAssertNil(ReplaceTakeSelectionResolver.resolve(
            editedRange: TimeRange(start: -1, end: 1), segments: segments))
        XCTAssertNil(ReplaceTakeSelectionResolver.resolve(
            editedRange: TimeRange(start: 6, end: 8), segments: segments))
    }
}
