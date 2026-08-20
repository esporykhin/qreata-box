import XCTest
import EditModel
@testable import Transcription

final class WordCutTests: XCTestCase {
    // MARK: - isVisible

    func testWordFullyInsideKeptSegmentIsVisible() {
        let segments = [EditSegment(id: "s1", start: 0, end: 10)]
        let word = TranscriptWord(start: 2, end: 3, text: "hello")
        XCTAssertTrue(WordCut.isVisible(word: word, segments: segments))
    }

    func testWordFullyInsideCutRegionIsNotVisible() {
        // Kept: [0,2) and [5,10) — [2,5) is cut.
        let segments = [EditSegment(id: "s1", start: 0, end: 2), EditSegment(id: "s2", start: 5, end: 10)]
        let word = TranscriptWord(start: 3, end: 4, text: "gone")
        XCTAssertFalse(WordCut.isVisible(word: word, segments: segments))
    }

    func testWordStraddlingCutBoundaryFollowsMidpoint() {
        // Kept: [0,2) and [5,10) — [2,5) is cut. Word [1,3): midpoint 2.0 sits exactly at
        // the cut boundary (source-time 2 is the end of the first kept segment, i.e. no
        // longer inside it) — not visible.
        let segments = [EditSegment(id: "s1", start: 0, end: 2), EditSegment(id: "s2", start: 5, end: 10)]
        let wordAtBoundary = TranscriptWord(start: 1, end: 3, text: "boundary")
        XCTAssertFalse(WordCut.isVisible(word: wordAtBoundary, segments: segments))

        // Word [0.5,3.0): midpoint 1.75, inside [0,2) — visible.
        let wordMostlyKept = TranscriptWord(start: 0.5, end: 3.0, text: "mostlyKept")
        XCTAssertTrue(WordCut.isVisible(word: wordMostlyKept, segments: segments))
    }

    func testEmptySegmentsMeansNoWordIsVisible() {
        let word = TranscriptWord(start: 1, end: 2, text: "orphan")
        XCTAssertFalse(WordCut.isVisible(word: word, segments: []))
    }

    // MARK: - removalRanges

    func testEmptyWordsProducesNoRanges() {
        XCTAssertEqual(WordCut.removalRanges(words: [], padding: 0.04), [])
    }

    func testSingleWordGetsPaddedOnBothSides() {
        let word = TranscriptWord(start: 2.0, end: 2.5, text: "hi")
        XCTAssertEqual(WordCut.removalRanges(words: [word], padding: 0.04),
                       [TimeRange(start: 1.96, end: 2.54)])
    }

    func testPaddingIsClampedToZeroNearSourceStart() {
        let word = TranscriptWord(start: 0.01, end: 0.5, text: "hi")
        XCTAssertEqual(WordCut.removalRanges(words: [word], padding: 0.04),
                       [TimeRange(start: 0, end: 0.54)])
    }

    func testOverlappingPaddedWordsMergeIntoOneRange() {
        // Two adjacent words whose padding makes them touch/overlap merge into one range.
        let words = [
            TranscriptWord(start: 1.0, end: 1.5, text: "one"),
            TranscriptWord(start: 1.52, end: 2.0, text: "two")
        ]
        XCTAssertEqual(WordCut.removalRanges(words: words, padding: 0.04),
                       [TimeRange(start: 0.96, end: 2.04)])
    }

    func testNonOverlappingWordsProduceSeparateRanges() {
        let words = [
            TranscriptWord(start: 1.0, end: 1.2, text: "one"),
            TranscriptWord(start: 5.0, end: 5.2, text: "two")
        ]
        XCTAssertEqual(WordCut.removalRanges(words: words, padding: 0.04),
                       [TimeRange(start: 0.96, end: 1.24), TimeRange(start: 4.96, end: 5.24)])
    }

    func testWordsOutOfOrderAreSortedBeforeMerging() {
        let words = [
            TranscriptWord(start: 5.0, end: 5.2, text: "two"),
            TranscriptWord(start: 1.0, end: 1.2, text: "one")
        ]
        XCTAssertEqual(WordCut.removalRanges(words: words, padding: 0.04),
                       [TimeRange(start: 0.96, end: 1.24), TimeRange(start: 4.96, end: 5.24)])
    }
}
