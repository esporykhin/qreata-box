import XCTest
@testable import Transcription

/// Coding coverage for `words` being an additive-optional field on `TranscriptSegment`:
/// existing `transcript.json` files written before word timestamps shipped have no
/// `"words"` key at all, and must still decode (as `words == nil`), while a freshly
/// written transcript with words round-trips losslessly.
final class TranscriptCodingTests: XCTestCase {
    func testOldJSONWithoutWordsKeyDecodes() throws {
        let json = """
        {
          "locale": "ru-RU",
          "createdAt": "2026-08-10T10:00:00.000Z",
          "segments": [
            {"start": 0, "end": 1.5, "text": "привет"}
          ]
        }
        """
        let transcript = try JSONDecoder().decode(Transcript.self, from: Data(json.utf8))
        XCTAssertEqual(transcript.segments, [TranscriptSegment(start: 0, end: 1.5, text: "привет")])
        XCTAssertNil(transcript.segments[0].words)
    }

    func testRoundTripWithWords() throws {
        let transcript = Transcript(
            locale: "ru-RU",
            segments: [
                TranscriptSegment(start: 0, end: 1.5, text: "привет мир",
                                  words: [
                                      TranscriptWord(start: 0, end: 0.6, text: "привет"),
                                      TranscriptWord(start: 0.7, end: 1.5, text: "мир")
                                  ])
            ],
            createdAt: "2026-08-10T10:00:00.000Z"
        )

        let data = try JSONEncoder().encode(transcript)
        let decoded = try JSONDecoder().decode(Transcript.self, from: data)

        XCTAssertEqual(decoded, transcript)
        XCTAssertEqual(decoded.segments[0].words?.count, 2)
    }

    func testSegmentWithNilWordsRoundTrips() throws {
        let transcript = Transcript(locale: "ru-RU",
                                    segments: [TranscriptSegment(start: 0, end: 1, text: "hi")],
                                    createdAt: "2026-08-10T10:00:00.000Z")

        let data = try JSONEncoder().encode(transcript)
        let decoded = try JSONDecoder().decode(Transcript.self, from: data)

        XCTAssertEqual(decoded, transcript)
        XCTAssertNil(decoded.segments[0].words)
    }
}
