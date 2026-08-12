import XCTest
@testable import Transcription

final class SegmentPostProcessingTests: XCTestCase {
    func testEmptyInputReturnsEmpty() {
        XCTAssertEqual(SegmentPostProcessing.process([]), [])
    }

    func testDropsEmptyAndWhitespaceOnlySegments() {
        let raw = [
            TranscriptSegment(start: 0, end: 1, text: "  "),
            TranscriptSegment(start: 1, end: 2, text: ""),
            TranscriptSegment(start: 2, end: 3, text: "hello")
        ]
        XCTAssertEqual(SegmentPostProcessing.process(raw),
                       [TranscriptSegment(start: 2, end: 3, text: "hello")])
    }

    func testTrimsWhitespaceAroundText() {
        let raw = [TranscriptSegment(start: 0, end: 1, text: "  hi there  ")]
        XCTAssertEqual(SegmentPostProcessing.process(raw),
                       [TranscriptSegment(start: 0, end: 1, text: "hi there")])
    }

    func testKeepsSegmentsAtOrAboveThresholdSeparate() {
        let raw = [
            TranscriptSegment(start: 0, end: 0.4, text: "one"),
            TranscriptSegment(start: 0.4, end: 0.9, text: "two")
        ]
        XCTAssertEqual(SegmentPostProcessing.process(raw), raw)
    }

    func testMergesShortFragmentForwardIntoFollower() {
        let raw = [
            TranscriptSegment(start: 0, end: 0.2, text: "hi"),
            TranscriptSegment(start: 0.2, end: 1.0, text: "there")
        ]
        XCTAssertEqual(SegmentPostProcessing.process(raw),
                       [TranscriptSegment(start: 0, end: 1.0, text: "hi there")])
    }

    func testChainsMultipleShortFragmentsUntilThresholdReached() {
        let raw = [
            TranscriptSegment(start: 0, end: 0.1, text: "a"),
            TranscriptSegment(start: 0.1, end: 0.2, text: "b"),
            TranscriptSegment(start: 0.2, end: 0.5, text: "c"),
            TranscriptSegment(start: 0.5, end: 1.5, text: "long one")
        ]
        XCTAssertEqual(SegmentPostProcessing.process(raw),
                       [TranscriptSegment(start: 0, end: 0.5, text: "a b c"),
                        TranscriptSegment(start: 0.5, end: 1.5, text: "long one")])
    }

    func testLastShortFragmentMergesBackwardIntoPrevious() {
        let raw = [
            TranscriptSegment(start: 0, end: 1.0, text: "hello world"),
            TranscriptSegment(start: 1.0, end: 1.1, text: "hi")
        ]
        XCTAssertEqual(SegmentPostProcessing.process(raw),
                       [TranscriptSegment(start: 0, end: 1.1, text: "hello world hi")])
    }

    func testSingleShortFragmentIsKeptAsIsWhenNoNeighborExists() {
        let raw = [TranscriptSegment(start: 0, end: 0.1, text: "hi")]
        XCTAssertEqual(SegmentPostProcessing.process(raw), raw)
    }

    func testStripsWhisperControlMarkersFromText() {
        let raw = "<|startoftranscript|><|ru|><|transcribe|><|0.00|> Раз, два, три.<|7.00|><|endoftext|>"
        XCTAssertEqual(SegmentPostProcessing.stripSpecialTokens(raw), " Раз, два, три.")
    }

    func testStripKeepsPlainTextUntouched() {
        XCTAssertEqual(SegmentPostProcessing.stripSpecialTokens("Раз, два, три."), "Раз, два, три.")
    }

    func testStripKeepsLoneAngleAndPipeCharacters() {
        XCTAssertEqual(SegmentPostProcessing.stripSpecialTokens("a < b | c |> d"), "a < b | c |> d")
    }

    func testProcessStripsMarkersBeforeMerging() {
        let raw = [
            TranscriptSegment(start: 0, end: 1.0, text: "<|ru|>привет<|0.00|>"),
            TranscriptSegment(start: 1.0, end: 2.0, text: "<|endoftext|>")
        ]
        XCTAssertEqual(SegmentPostProcessing.process(raw),
                       [TranscriptSegment(start: 0, end: 1.0, text: "привет")])
    }
}
