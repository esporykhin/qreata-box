import XCTest
import EditModel
@testable import Transcription

final class TranscriptMapperTests: XCTestCase {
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
