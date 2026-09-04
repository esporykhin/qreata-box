import XCTest
@testable import EditModel

final class SilenceDetectorTests: XCTestCase {
    private let settings = SilenceDetector.Settings(threshold: 0.06, minDuration: 0.8, edgePadding: 0.12)

    func testDegenerateInputsReturnNoRanges() {
        XCTAssertEqual(SilenceDetector.ranges(samples: [], sampleRate: 10, micLeadIn: 0,
                                              duration: 10, settings: settings), [])
        XCTAssertEqual(SilenceDetector.ranges(samples: [0, 0, 0], sampleRate: 0, micLeadIn: 0,
                                              duration: 10, settings: settings), [])
        XCTAssertEqual(SilenceDetector.ranges(samples: [0, 0, 0], sampleRate: 10, micLeadIn: 0,
                                              duration: 0, settings: settings), [])
    }

    func testPureSilenceReturnsWholeRangeShrunkByEdgePadding() {
        // 10 samples/sec * 10s = 100 samples, all below threshold, no leadIn.
        let samples = [Float](repeating: 0, count: 100)
        let result = SilenceDetector.ranges(samples: samples, sampleRate: 10, micLeadIn: 0,
                                            duration: 10, settings: settings)

        XCTAssertEqual(result.count, 1)
        assertRange(result[0], start: 0.12, end: 9.88)
    }

    func testSpeechSilenceSpeechDetectsOnlyTheMiddleGap() {
        // 10 samples/sec: 2s loud speech, 2s silence, 2s loud speech.
        var samples = [Float](repeating: 0.8, count: 20)
        samples += [Float](repeating: 0.0, count: 20)
        samples += [Float](repeating: 0.8, count: 20)

        let result = SilenceDetector.ranges(samples: samples, sampleRate: 10, micLeadIn: 0,
                                            duration: 6, settings: settings)

        XCTAssertEqual(result.count, 1)
        assertRange(result[0], start: 2.12, end: 3.88)
    }

    func testBelowMinDurationSilenceIsIgnored() {
        // Middle silence is only 0.5s — below the 0.8s minDuration — so it's dropped
        // even though the surrounding speech is well clear of it.
        var samples = [Float](repeating: 0.8, count: 20)
        samples += [Float](repeating: 0.0, count: 5)
        samples += [Float](repeating: 0.8, count: 20)

        let result = SilenceDetector.ranges(samples: samples, sampleRate: 10, micLeadIn: 0,
                                            duration: 4.5, settings: settings)

        XCTAssertTrue(result.isEmpty)
    }

    func testEdgePaddingShrinksBothEndsOfEachRange() {
        // 1s of silence at 10 samples/sec, generous minDuration/padding to isolate the
        // shrink math: raw run is [1, 2) seconds, shrunk 0.3s on each side.
        var samples = [Float](repeating: 0.8, count: 10)
        samples += [Float](repeating: 0.0, count: 10)
        samples += [Float](repeating: 0.8, count: 10)
        let tightSettings = SilenceDetector.Settings(threshold: 0.06, minDuration: 0.5, edgePadding: 0.3)

        let result = SilenceDetector.ranges(samples: samples, sampleRate: 10, micLeadIn: 0,
                                            duration: 3, settings: tightSettings)

        XCTAssertEqual(result.count, 1)
        assertRange(result[0], start: 1.3, end: 1.7)
    }

    func testPaddingShrinkCanEliminateAShortRangeEntirely() {
        // Raw silence is exactly minDuration (0.8s) so it passes the length gate, but
        // 2 * edgePadding (0.24s) doesn't leave anything after shrinking — dropped.
        let tightSettings = SilenceDetector.Settings(threshold: 0.06, minDuration: 0.8, edgePadding: 0.5)
        var samples = [Float](repeating: 0.8, count: 10)
        samples += [Float](repeating: 0.0, count: 8)
        samples += [Float](repeating: 0.8, count: 10)

        let result = SilenceDetector.ranges(samples: samples, sampleRate: 10, micLeadIn: 0,
                                            duration: 2.8, settings: tightSettings)

        XCTAssertTrue(result.isEmpty)
    }

    func testNegativeLeadInShiftsRangesLaterInSessionTime() {
        // micLeadIn = -2: the mic file's own content starts 2s after session zero, so a
        // silent run at file time [1, 4) reads as session time [3, 6).
        var samples = [Float](repeating: 0.8, count: 10)
        samples += [Float](repeating: 0.0, count: 30)
        samples += [Float](repeating: 0.8, count: 10)

        let result = SilenceDetector.ranges(samples: samples, sampleRate: 10, micLeadIn: -2,
                                            duration: 10, settings: settings)

        XCTAssertEqual(result.count, 1)
        assertRange(result[0], start: 3.12, end: 5.88)
    }

    func testPositiveLeadInClampsSessionStartAtZeroNotLeadIn() {
        // micLeadIn = 2: file time [0, 3) → session time [-2, 1) — below-zero half
        // clamps to 0 (the resulting session time, never leadIn itself), per
        // `WaveformPlan.sampleRange`'s own convention.
        var samples = [Float](repeating: 0.0, count: 30)
        samples += [Float](repeating: 0.8, count: 10)

        let result = SilenceDetector.ranges(samples: samples, sampleRate: 10, micLeadIn: 2,
                                            duration: 5, settings: settings)

        XCTAssertEqual(result.count, 1)
        assertRange(result[0], start: 0, end: 0.88)
    }

    func testDurationClampsTrailingRangeEnd() {
        var samples = [Float](repeating: 0.8, count: 10)
        samples += [Float](repeating: 0.0, count: 30)

        let result = SilenceDetector.ranges(samples: samples, sampleRate: 10, micLeadIn: 0,
                                            duration: 3, settings: settings)

        XCTAssertEqual(result.count, 1)
        assertRange(result[0], start: 1.12, end: 3)
    }

    func testSpeechRangesReturnOnlyGapsBetweenWords() {
        let speech = [
            TimeRange(start: 0.5, end: 2),
            TimeRange(start: 3, end: 4),
            TimeRange(start: 6, end: 9.5)
        ]

        let result = SilenceDetector.ranges(speechRanges: speech, duration: 10,
                                            settings: settings)

        XCTAssertEqual(result.count, 2)
        assertRange(result[0], start: 2.12, end: 2.88)
        assertRange(result[1], start: 4.12, end: 5.88)
    }

    func testSpeechRangesMergeOverlapClampAndIgnoreOutOfBoundsTranscriptData() {
        let speech = [
            TimeRange(start: -2, end: 1),
            TimeRange(start: 0.8, end: 2),
            TimeRange(start: 4, end: 5),
            TimeRange(start: 20, end: 22)
        ]

        let result = SilenceDetector.ranges(speechRanges: speech, duration: 6,
                                            settings: settings)

        XCTAssertEqual(result.count, 2)
        assertRange(result[0], start: 2.12, end: 3.88)
        assertRange(result[1], start: 5.12, end: 5.88)
    }

    func testSpeechRangesRejectDegenerateInputAndShortPauses() {
        XCTAssertEqual(SilenceDetector.ranges(speechRanges: [], duration: 10,
                                              settings: settings), [])
        XCTAssertEqual(SilenceDetector.ranges(
            speechRanges: [TimeRange(start: 0, end: 4.7), TimeRange(start: 5.3, end: 10)],
            duration: 10, settings: settings
        ), [])
    }

    private func assertRange(_ range: TimeRange, start: Double, end: Double,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(range.start, start, accuracy: 0.000_001, file: file, line: line)
        XCTAssertEqual(range.end, end, accuracy: 0.000_001, file: file, line: line)
    }
}
