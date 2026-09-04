import XCTest
@testable import Transcription

final class CaptionCueTests: XCTestCase {
    private let transcript = Transcript(
        locale: "en",
        segments: [TranscriptSegment(
            start: 0, end: 4, text: "one two three four five six",
            words: [
                TranscriptWord(start: 0.0, end: 0.4, text: "one"),
                TranscriptWord(start: 0.5, end: 0.9, text: "two"),
                TranscriptWord(start: 1.0, end: 1.4, text: "three"),
                TranscriptWord(start: 1.5, end: 1.9, text: "four"),
                TranscriptWord(start: 2.0, end: 2.4, text: "five"),
                TranscriptWord(start: 2.5, end: 2.9, text: "six")
            ])],
        createdAt: "now")

    func testHighlightsWordAtPlaybackTime() {
        XCTAssertEqual(CaptionCue.at(1.1, in: transcript),
                       CaptionCue(words: ["one", "two", "three", "four"], activeWordIndex: 2))
    }

    func testAdvancesToNextShortPhrase() {
        XCTAssertEqual(CaptionCue.at(2.1, in: transcript),
                       CaptionCue(words: ["five", "six"], activeWordIndex: 0))
    }

    func testHidesOutsideSpeech() {
        XCTAssertNil(CaptionCue.at(3.5, in: transcript))
    }
}
