import CoreGraphics
import XCTest
@testable import EditModel

final class WordTokenPlanTests: XCTestCase {
    /// Identity mapping (1 edited second = 1 pixel) so expected pixel math stays simple.
    private let identity: (Double) -> CGFloat = { CGFloat($0) }

    func testSplitsSegmentTextIntoEqualWidthWordChips() {
        let segments = [WordTokenPlan.SegmentInput(start: 0, end: 4, text: "привет как дела")]
        let editSegments = [EditSegment(id: "s1", start: 0, end: 10)]

        let chips = WordTokenPlan.chips(segments: segments, editSegments: editSegments, xForEdited: identity)

        XCTAssertEqual(chips.map(\.text), ["привет", "как", "дела"])
        XCTAssertEqual(chips.map(\.x), [0, 4.0 / 3, 8.0 / 3], accuracy: 0.001)
        for chip in chips {
            XCTAssertEqual(chip.width, 4.0 / 3, accuracy: 0.001)
        }
    }

    func testChipsClippedToVisibleEditedRange() {
        // Segment's session time [0,4) falls entirely inside the cut region [0,5) removed
        // by a segment list that only keeps source time [5,10) — no chips should render.
        let segments = [WordTokenPlan.SegmentInput(start: 0, end: 4, text: "hidden words here")]
        let editSegments = [EditSegment(id: "s1", start: 5, end: 10)]

        let chips = WordTokenPlan.chips(segments: segments, editSegments: editSegments, xForEdited: identity)
        XCTAssertTrue(chips.isEmpty)
    }

    func testPartiallyCutSegmentShrinksToSurvivingSpan() {
        // Segment spans source [2,8); only [2,5) survives (edited [0,3)), [5,8) is cut.
        let segments = [WordTokenPlan.SegmentInput(start: 2, end: 8, text: "one two")]
        let editSegments = [EditSegment(id: "s1", start: 2, end: 5)]

        let chips = WordTokenPlan.chips(segments: segments, editSegments: editSegments, xForEdited: identity)

        XCTAssertEqual(chips.count, 2)
        XCTAssertEqual(chips.map(\.width), [1.5, 1.5], accuracy: 0.001)
    }

    func testEmptyTextProducesNoChips() {
        let segments = [WordTokenPlan.SegmentInput(start: 0, end: 4, text: "   ")]
        let editSegments = [EditSegment(id: "s1", start: 0, end: 10)]

        let chips = WordTokenPlan.chips(segments: segments, editSegments: editSegments, xForEdited: identity)
        XCTAssertTrue(chips.isEmpty)
    }

    func testSeekEditedTimeIsChipMidpoint() {
        let segments = [WordTokenPlan.SegmentInput(start: 0, end: 2, text: "a b")]
        let editSegments = [EditSegment(id: "s1", start: 0, end: 10)]

        let chips = WordTokenPlan.chips(segments: segments, editSegments: editSegments, xForEdited: identity)

        XCTAssertEqual(chips.count, 2)
        XCTAssertEqual(chips[0].seekEditedTime, 0.5, accuracy: 0.001)
        XCTAssertEqual(chips[1].seekEditedTime, 1.5, accuracy: 0.001)
    }

    func testMultipleSegmentsAccumulateInOrder() {
        let segments = [
            WordTokenPlan.SegmentInput(start: 0, end: 2, text: "first"),
            WordTokenPlan.SegmentInput(start: 2, end: 4, text: "second")
        ]
        let editSegments = [EditSegment(id: "s1", start: 0, end: 10)]

        let chips = WordTokenPlan.chips(segments: segments, editSegments: editSegments, xForEdited: identity)
        XCTAssertEqual(chips.map(\.text), ["first", "second"])
    }
}

private func XCTAssertEqual(_ expression1: [CGFloat], _ expression2: [CGFloat], accuracy: CGFloat,
                            file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(expression1.count, expression2.count, file: file, line: line)
    for (a, b) in zip(expression1, expression2) {
        XCTAssertEqual(a, b, accuracy: accuracy, file: file, line: line)
    }
}
