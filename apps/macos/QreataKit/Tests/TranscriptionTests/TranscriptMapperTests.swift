import XCTest
import EditModel
@testable import Transcription

final class TranscriptMapperTests: XCTestCase {
    func testVisibleSourceSegmentsFollowEditOrderAndHideReplacedWords() {
        let transcript = Transcript(locale: "en-US", segments: [
            TranscriptSegment(start: 0, end: 2, text: "old", words: [
                TranscriptWord(start: 0.2, end: 0.5, text: "old")
            ]),
            TranscriptSegment(start: 10, end: 12, text: "new take", words: [
                TranscriptWord(start: 10.1, end: 10.4, text: "new"),
                TranscriptWord(start: 10.5, end: 10.9, text: "take")
            ]),
            TranscriptSegment(start: 3, end: 4, text: "after")
        ], createdAt: "now", timebase: MicTimebase.sessionMarker)
        let edit = [EditSegment(id: "replacement", start: 10, end: 12),
                    EditSegment(id: "after", start: 3, end: 4)]

        let result = TranscriptMapper.visibleSourceSegments(transcript, segments: edit)

        XCTAssertEqual(result.map(\.text), ["new take", "after"])
        XCTAssertEqual(result.first?.start, 10.1)
        XCTAssertEqual(result.first?.words?.count, 2)
    }

    func makeTranscript(_ segments: [(Double, Double, String)]) -> Transcript {
        Transcript(locale: "ru-RU",
                  segments: segments.map { TranscriptSegment(start: $0.0, end: $0.1, text: $0.2) },
                  createdAt: "2026-08-10T10:00:00.000Z")
    }

    func testNoCutsMapsIdentity() {
        // One segment spanning the whole source range: edited time == source time.
        let segments = [EditSegment(id: "s1", start: 0, end: 10)]
        let transcript = makeTranscript([(1, 3, "hello")])
        XCTAssertEqual(TranscriptMapper.editedSegments(transcript, segments: segments),
                       [TranscriptSegment(start: 1, end: 3, text: "hello")])
    }

    func testSegmentFullyInsideACutIsDropped() {
        // Kept: [0,2) and [5,10). A transcript segment entirely within the [2,5) cut.
        let segments = [EditSegment(id: "s1", start: 0, end: 2), EditSegment(id: "s2", start: 5, end: 10)]
        let transcript = makeTranscript([(3, 4, "cut speech")])
        XCTAssertEqual(TranscriptMapper.editedSegments(transcript, segments: segments), [])
    }

    func testSegmentStraddlingACutProducesTwoClippedPieces() {
        // Kept: [0,2) then [5,10) — edited timeline is [0,2) followed by [2,7).
        // Transcript segment [1,6) straddles the cut [2,5): overlaps [1,2) in the first
        // kept range and [5,6) in the second.
        let segments = [EditSegment(id: "s1", start: 0, end: 2), EditSegment(id: "s2", start: 5, end: 10)]
        let transcript = makeTranscript([(1, 6, "straddling speech")])

        let result = TranscriptMapper.editedSegments(transcript, segments: segments)

        // First piece: source [1,2) -> edited [1,2).
        // Second piece: source [5,6) -> edited [2,3) (2 = end of first kept segment's
        // edited span, +1s of the second kept segment).
        XCTAssertEqual(result, [
            TranscriptSegment(start: 1, end: 2, text: "straddling speech"),
            TranscriptSegment(start: 2, end: 3, text: "straddling speech")
        ])
    }

    func testSegmentClippedAtTrailingCutBoundary() {
        let segments = [EditSegment(id: "s1", start: 0, end: 5)]
        let transcript = makeTranscript([(4, 8, "trailing")])
        XCTAssertEqual(TranscriptMapper.editedSegments(transcript, segments: segments),
                       [TranscriptSegment(start: 4, end: 5, text: "trailing")])
    }

    func testEmptyTranscriptMapsToEmpty() {
        let segments = [EditSegment(id: "s1", start: 0, end: 10)]
        XCTAssertEqual(TranscriptMapper.editedSegments(makeTranscript([]), segments: segments), [])
    }
}
