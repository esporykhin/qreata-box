import EditModel
import XCTest
@testable import Transcription

final class FillerWordDetectorTests: XCTestCase {
    func testStandaloneHesitationsProduceHighConfidenceDeletionRanges() {
        let result = analyze([
            segment(1, 1.3, "Эээ..."),
            segment(3, 3.2, "м-м")
        ])

        XCTAssertEqual(result.candidates.map(\.confidence), [.high, .high])
        XCTAssertEqual(result.candidates.map(\.matchedText), ["эээ", "м-м"])
        assertRanges(result.deletionRanges, equalTo: [range(0.94, 1.36), range(2.94, 3.26)])
    }

    func testHyphenatedHesitationAndMultipleHesitationsInOneSegmentAreAutomatic() {
        let result = analyze([segment(1, 1.4, "э-э, мм")])

        XCTAssertEqual(result.candidates.map(\.matchedText), ["э-э", "мм"])
        XCTAssertTrue(result.candidates.allSatisfy { $0.confidence == .high })
        XCTAssertEqual(result.deletionRanges, [range(0.94, 1.46)])
    }

    func testContextualWordsAndPhrasesAreAlwaysReviewOnly() {
        let result = analyze([
            segment(0, 0.3, "Ну"),
            segment(1, 1.3, "типа"),
            segment(2, 2.3, "как бы"),
            segment(3, 3.3, "в общем")
        ])

        XCTAssertEqual(result.candidates.map(\.matchedText), ["ну", "типа", "как бы", "в общем"])
        XCTAssertTrue(result.candidates.allSatisfy { $0.confidence == .review })
        XCTAssertTrue(result.candidates.allSatisfy { $0.reason.contains("требует проверки") })
        XCTAssertTrue(result.deletionRanges.isEmpty)
    }

    func testDoesNotMatchPartsOfNormalWords() {
        let result = analyze([
            segment(0, 1, "этаж и эмоция"),
            segment(1, 2, "типаж проекта"),
            segment(2, 3, "кабы знать"),
            segment(3, 4, "значительный вотум")
        ], duration: 4)

        XCTAssertTrue(result.candidates.isEmpty)
        XCTAssertTrue(result.deletionRanges.isEmpty)
    }

    func testEmbeddedHesitationIsReviewOnlyBecauseTimestampCoversWholeSegment() {
        let result = analyze([segment(1, 3, "Это, эээ, уже работает")])

        XCTAssertEqual(result.candidates.first?.matchedText, "эээ")
        XCTAssertEqual(result.candidates.first?.confidence, .review)
        XCTAssertTrue(result.candidates.first?.reason.contains("грубыми") == true)
        XCTAssertTrue(result.deletionRanges.isEmpty)
    }

    func testLongStandaloneHesitationRequiresReview() {
        let result = analyze([segment(0, 2, "эм")], duration: 3)

        XCTAssertEqual(result.candidates.first?.confidence, .review)
        XCTAssertTrue(result.deletionRanges.isEmpty)
    }

    func testPaddingIsClampedToRecordingBounds() {
        let detector = FillerWordDetector(configuration: .init(padding: 0.2, mergeGap: 0.05))
        let result = detector.analyze([segment(-0.1, 0.3, "ээ"), segment(0.8, 1.2, "эм")], duration: 1)

        assertRanges(result.deletionRanges, equalTo: [range(0, 0.5), range(0.6, 1)])
    }

    func testInvalidTimestampsAndInvalidRecordingDurationAreIgnored() {
        let segments = [
            segment(2, 1, "ээ"),
            segment(.nan, 1, "эм"),
            segment(4, 5, "мм")
        ]

        XCTAssertTrue(analyze(segments, duration: 3).candidates.isEmpty)
        XCTAssertTrue(analyze([segment(0, 0.3, "ээ")], duration: .infinity).candidates.isEmpty)
    }

    func testRangesMergeWithinGapAndStayDisjointWhenMergeWouldExceedMaximum() {
        let detector = FillerWordDetector(configuration: .init(
            padding: 0,
            mergeGap: 0.2,
            maximumAutomaticSegmentDuration: 1,
            maximumDeletionDuration: 0.7
        ))

        let merged = detector.analyze([segment(1, 1.2, "ээ"), segment(1.3, 1.5, "эм")], duration: 3)
        let limited = detector.analyze([segment(0, 0.4, "ээ"), segment(0.3, 0.9, "эм")], duration: 2)

        XCTAssertEqual(merged.deletionRanges, [range(1, 1.5)])
        XCTAssertEqual(limited.deletionRanges, [range(0, 0.4)])
    }

    func testUnsafeConfigurationCannotCreateInvalidAutomaticRanges() {
        var configuration = FillerWordDetector.Configuration(padding: .nan, maximumDeletionDuration: .infinity)
        configuration.mergeGap = -.infinity
        let result = FillerWordDetector(configuration: configuration).analyze([segment(0, 0.3, "ээ")], duration: 1)

        XCTAssertTrue(result.deletionRanges.isEmpty)
    }

    private func analyze(_ segments: [TranscriptSegment], duration: Double = 5) -> FillerWordAnalysis {
        FillerWordDetector().analyze(segments, duration: duration)
    }

    private func segment(_ start: Double, _ end: Double, _ text: String) -> TranscriptSegment {
        TranscriptSegment(start: start, end: end, text: text)
    }

    private func range(_ start: Double, _ end: Double) -> TimeRange {
        TimeRange(start: start, end: end)
    }

    private func assertRanges(_ actual: [TimeRange], equalTo expected: [TimeRange],
                              file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.count, expected.count, file: file, line: line)
        for (actualRange, expectedRange) in zip(actual, expected) {
            XCTAssertEqual(actualRange.start, expectedRange.start, accuracy: 0.000_001, file: file, line: line)
            XCTAssertEqual(actualRange.end, expectedRange.end, accuracy: 0.000_001, file: file, line: line)
        }
    }
}
