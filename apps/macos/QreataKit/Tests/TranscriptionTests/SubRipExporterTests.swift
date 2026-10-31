import EditModel
import XCTest
@testable import Transcription

final class SubRipExporterTests: XCTestCase {
    private func transcript(_ words: [TranscriptWord]) -> Transcript {
        Transcript(locale: "ru", segments: [TranscriptSegment(start: 0, end: 12,
            text: words.map(\.text).joined(separator: " "), words: words)],
            createdAt: "now", timebase: MicTimebase.sessionMarker)
    }

    private func state(_ segments: [EditSegment]) -> EditState {
        var state = EditState.initial(duration: 12, now: "now")
        state.segments = segments
        return state
    }

    private func word(_ start: Double, _ end: Double, _ text: String) -> TranscriptWord {
        TranscriptWord(start: start, end: end, text: text)
    }

    func testCutsSpeedAndSilentIntervalsUseEditedTimeline() throws {
        let source = transcript([word(0, 1, "First"), word(2, 3, "Removed"), word(4, 5, "Second"),
                                 word(6, 7, "Silent"), word(8, 9, "Last")])
        let edit = state([EditSegment(id: "a", start: 0, end: 2, speed: 2),
                          EditSegment(id: "b", start: 4, end: 6, speed: 0.5),
                          EditSegment(id: "c", start: 6, end: 8, muted: true),
                          EditSegment(id: "d", start: 8, end: 10)])
        XCTAssertEqual(try SubRipExporter.string(transcript: source, state: edit), """
        1
        00:00:00,000 --> 00:00:00,500
        First

        2
        00:00:01,000 --> 00:00:03,000
        Second

        3
        00:00:07,000 --> 00:00:08,000
        Last


        """)
    }

    func testReorderedAndRepeatedSourceRangesMapEachOccurrence() throws {
        let source = transcript([word(0, 1, "A"), word(8, 9, "B")])
        let edit = state([EditSegment(id: "b", start: 8, end: 10),
                          EditSegment(id: "a", start: 0, end: 2, speed: 2),
                          EditSegment(id: "repeat", start: 8, end: 10, speed: 4)])
        let srt = try SubRipExporter.string(transcript: source, state: edit)
        XCTAssertTrue(srt.contains("00:00:00,000 --> 00:00:01,000\nB"))
        XCTAssertTrue(srt.contains("00:00:02,000 --> 00:00:02,500\nA"))
        XCTAssertTrue(srt.contains("00:00:03,000 --> 00:00:03,250\nB"))
    }

    func testTrimBoundaryUsesWordMidpointAndClipsVisibleWord() throws {
        let source = transcript([word(0, 1, "left"), word(1, 2, "middle"), word(2, 3, "right")])
        let edit = state([EditSegment(id: "trim", start: 0.5, end: 2.5)])
        let srt = try SubRipExporter.string(transcript: source, state: edit)
        XCTAssertEqual(srt, "1\n00:00:00,000 --> 00:00:01,500\nleft middle\n\n")
    }

    func testUnicodeLiteralMarkupAndBlockSeparatorsAreSafe() throws {
        let source = transcript([word(0, 1, "Привет 👩‍💻 café"),
                                 word(1, 2, "\n\n<i>A&B</i>\t1 --> 2\u{0000}")])
        let srt = try SubRipExporter.string(transcript: source, state: state([EditSegment(id: "a", start: 0, end: 3)]))
        XCTAssertEqual(srt, "1\n00:00:00,000 --> 00:00:02,000\nПривет 👩‍💻 café &lt;i&gt;A&amp;B&lt;/i&gt; 1 --&gt; 2\n\n")
        XCTAssertNotNil(srt.data(using: .utf8))
    }

    func testMillisecondRoundingCarriesAcrossHour() throws {
        let source = Transcript(locale: "en", segments: [TranscriptSegment(start: 3599.9996, end: 3600.5, text: "Hour")],
                                createdAt: "now", timebase: MicTimebase.sessionMarker)
        XCTAssertEqual(try SubRipExporter.string(transcript: source,
            state: state([EditSegment(id: "long", start: 0, end: 3601)])),
            "1\n01:00:00,000 --> 01:00:00,500\nHour\n\n")
    }

    func testPhraseOnlyTranscriptAllowsWholePhraseButRejectsCutThroughWords() throws {
        let source = Transcript(locale: "en", segments: [TranscriptSegment(start: 1, end: 3, text: "A phrase")],
                                createdAt: "now", timebase: MicTimebase.sessionMarker)
        let whole = state([EditSegment(id: "whole", start: 1, end: 4, speed: 0.25)])
        XCTAssertTrue(try SubRipExporter.string(transcript: source, state: whole)
            .contains("00:00:00,000 --> 00:00:08,000\nA phrase"))
        XCTAssertThrowsError(try SubRipExporter.string(transcript: source,
            state: state([EditSegment(id: "partial", start: 2, end: 4)]))) {
            XCTAssertEqual($0 as? SubRipExporter.Failure, .wordTimingsRequired)
        }
    }

    func testInvalidWordAndEditTimestampsFailWithoutIntegerOverflow() {
        for (start, end) in [(Double.nan, 1), (0, Double.infinity), (2, 1), (1, 1), (1e30, 2e30)] {
            XCTAssertThrowsError(try SubRipExporter.string(transcript: transcript([word(start, end, "bad")]),
                state: state([EditSegment(id: "a", start: 0, end: 12)])))
            XCTAssertThrowsError(try SubRipExporter.string(transcript: transcript([word(0, 1, "valid")]),
                state: state([EditSegment(id: "bad", start: start, end: end)])))
        }
        XCTAssertThrowsError(try SubRipExporter.string(transcript: transcript([word(0, 1, "valid")]),
            state: state([EditSegment(id: "negative", start: -1, end: 2)])))
    }

    func testMicrophonePrerollClipsAtSessionStartWithoutNegativeOutputTimestamp() throws {
        let source = Transcript(locale: "en", segments: [TranscriptSegment(start: -1, end: 1, text: "Start",
            words: [word(-1, 1, "Start")])], createdAt: "now", timebase: MicTimebase.sessionMarker)
        XCTAssertEqual(try SubRipExporter.string(transcript: source,
            state: state([EditSegment(id: "a", start: 0, end: 2)])),
            "1\n00:00:00,000 --> 00:00:01,000\nStart\n\n")
    }

    func testEmptyWhitespaceAndSubMillisecondSpeechFailRatherThanSaveEmptySidecar() {
        for words in [[], [word(0, 1, " \n\t")], [word(0, 0.0001, "tiny")]] {
            XCTAssertThrowsError(try SubRipExporter.string(transcript: transcript(words),
                state: state([EditSegment(id: "a", start: 0, end: 12)]))) {
                XCTAssertEqual($0 as? SubRipExporter.Failure, .noSpeech)
            }
        }
    }

    func testMutedMicrophoneOrRemovedSpeechDoesNotLeakOriginalWords() {
        let source = transcript([word(0, 1, "secret")])
        var edit = state([EditSegment(id: "a", start: 0, end: 12)])
        for mix in [AudioMixState(microphoneMuted: true), AudioMixState(microphoneGain: 0)] {
            edit.audioMix = mix
            XCTAssertThrowsError(try SubRipExporter.string(transcript: source, state: edit)) {
                XCTAssertEqual($0 as? SubRipExporter.Failure, .noSpeech)
            }
        }
        edit.audioMix = nil
        edit.segments = [EditSegment(id: "cut", start: 2, end: 4)]
        XCTAssertThrowsError(try SubRipExporter.string(transcript: source, state: edit)) {
            XCTAssertEqual($0 as? SubRipExporter.Failure, .noSpeech)
        }
    }

    func testReplacementOrSilencedMicrophoneRejectsStaleTranscriptButScreenEditAllowsIt() throws {
        let source = transcript([word(0, 1, "original")])
        var edit = state([EditSegment(id: "a", start: 0, end: 2)])
        for replacement in [String?.none, "voiceover.m4a"] {
            edit.trackMediaEdits = [TrackMediaEdit(role: .microphone, range: TimeRange(start: 0, end: 1),
                                                 relativeFile: replacement)]
            XCTAssertThrowsError(try SubRipExporter.string(transcript: source, state: edit)) {
                XCTAssertEqual($0 as? SubRipExporter.Failure, .microphoneEdits)
            }
        }
        edit.trackMediaEdits = [TrackMediaEdit(role: .screen, range: TimeRange(start: 0, end: 1))]
        XCTAssertTrue(try SubRipExporter.string(transcript: source, state: edit).contains("original"))
        edit.trackMediaEdits = [TrackMediaEdit(role: .microphone, range: TimeRange(start: 3, end: 4))]
        XCTAssertTrue(try SubRipExporter.string(transcript: source, state: edit).contains("original"))
    }

    func testLegacyMicrophoneTimeCannotBeMistakenForSessionTime() {
        let source = Transcript(locale: "en", segments: [], createdAt: "now")
        XCTAssertThrowsError(try SubRipExporter.string(transcript: source, state: state([]))) {
            XCTAssertEqual($0 as? SubRipExporter.Failure, .unalignedTranscript)
        }
    }

    func testOverlappingPhrasesDoNotCreateSimultaneousCuesOrLoseEqualStartText() throws {
        let source = Transcript(locale: "en", segments: [
            TranscriptSegment(start: 0, end: 2, text: "First"),
            TranscriptSegment(start: 0.0001, end: 1, text: "also first"),
            TranscriptSegment(start: 1.5, end: 3, text: "Next")
        ], createdAt: "now", timebase: MicTimebase.sessionMarker)
        XCTAssertEqual(try SubRipExporter.string(transcript: source,
            state: state([EditSegment(id: "a", start: 0, end: 4)])),
            "1\n00:00:00,000 --> 00:00:01,500\nFirst also first\n\n2\n00:00:01,500 --> 00:00:03,000\nNext\n\n")
    }
}
