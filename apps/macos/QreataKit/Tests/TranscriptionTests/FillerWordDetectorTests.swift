import EditModel
import XCTest
@testable import Transcription

final class FillerWordDetectorTests: XCTestCase {
    func testEnglishHesitationsAreDetectedWithoutMatchingOrdinaryWords() {
        let result = analyze([segment(1, 1.3, "Um..."), segment(2, 2.4, "u-h, ummm"),
                              segment(3, 4, "summer human umbrella")])
        XCTAssertEqual(result.candidates.map(\.matchedText), ["um", "u-h", "ummm"])
        XCTAssertTrue(result.candidates.allSatisfy { $0.confidence == .high })
        XCTAssertEqual(result.deletionRanges.count, 2)
        XCTAssertTrue(result.candidates.allSatisfy { $0.reason.contains("hesitation") })
    }

    func testEnglishContextualFillersNeverAutomaticallyDeleteMeaningfulSpeech() {
        let result = analyze([segment(0, 1, "I like this"),
                              segment(1, 2, "You know how it works"),
                              segment(2, 3, "I mean well"),
                              segment(3, 4, "kind of actually basically")])
        XCTAssertEqual(result.candidates.map(\.matchedText),
                       ["like", "you know", "i mean", "well", "kind of", "actually", "basically"])
        XCTAssertTrue(result.candidates.allSatisfy { $0.confidence == .review })
        XCTAssertTrue(result.deletionRanges.isEmpty)
    }

    func testEmbeddedEnglishHesitationRequiresReview() {
        let result = analyze([segment(0, 1, "This, uh, works")])
        XCTAssertEqual(result.candidates.first?.matchedText, "uh")
        XCTAssertEqual(result.candidates.first?.confidence, .review)
        XCTAssertTrue(result.deletionRanges.isEmpty)
    }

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

    // MARK: - Word-accurate ranges

    func testHesitationWithWordsUsesWordBoundsNotWholeSegment() {
        // Segment spans [1, 3), but the hesitation word itself only spans [1.5, 1.7) —
        // with word timings the candidate's range should hug the word, not the segment.
        let words = [word(1.0, 1.5, "это"), word(1.5, 1.7, "эээ"), word(1.8, 3.0, "работает")]
        let result = analyze([segment(1, 3, "это эээ работает", words: words)])

        XCTAssertEqual(result.candidates.count, 1)
        assertRanges(result.candidates.map(\.range), equalTo: [range(1.46, 1.74)])
    }

    func testContextualPhraseWithWordsSpansBothMatchedWords() {
        let words = [word(0, 0.4, "это"), word(0.4, 0.6, "как"), word(0.6, 1.0, "бы"), word(1.0, 1.5, "работает")]
        let result = analyze([segment(0, 1.5, "это как бы работает", words: words)])

        XCTAssertEqual(result.candidates.map(\.matchedText), ["как бы"])
        assertRanges(result.candidates.map(\.range), equalTo: [range(0.36, 1.04)])
    }

    func testWordAccurateRangeIsClampedToRecordingDuration() {
        let words = [word(0, 0.1, "ну"), word(0.1, 0.9, "работает")]
        let result = analyze([segment(0, 0.9, "ну работает", words: words)], duration: 0.12)

        XCTAssertEqual(result.candidates.count, 1)
        assertRanges(result.candidates.map(\.range), equalTo: [range(0, 0.12)])
    }

    func testWordCountMismatchFallsBackToWholeSegmentRange() {
        // Text tokenizes to 2 words but only 1 timed word is present — an inconsistent
        // transcript this detector must not misalign against.
        let words = [word(1, 1.4, "ну")]
        let result = analyze([segment(1, 2, "ну работает", words: words)])

        XCTAssertEqual(result.candidates.map(\.range), [range(1, 2)])
    }

    func testNilWordsFallsBackToWholeSegmentRangeExactlyAsBefore() {
        let result = analyze([segment(1, 2, "ну")])
        XCTAssertEqual(result.candidates.map(\.range), [range(1, 2)])
    }

    private func analyze(_ segments: [TranscriptSegment], duration: Double = 5) -> FillerWordAnalysis {
        FillerWordDetector().analyze(segments, duration: duration)
    }

    private func segment(_ start: Double, _ end: Double, _ text: String,
                         words: [TranscriptWord]? = nil) -> TranscriptSegment {
        TranscriptSegment(start: start, end: end, text: text, words: words)
    }

    private func word(_ start: Double, _ end: Double, _ text: String) -> TranscriptWord {
        TranscriptWord(start: start, end: end, text: text)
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
