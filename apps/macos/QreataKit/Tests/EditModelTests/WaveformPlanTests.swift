import XCTest
@testable import EditModel

final class WaveformPlanTests: XCTestCase {
    // MARK: - buckets

    func testBucketsEmptyInputReturnsZeros() {
        XCTAssertEqual(WaveformPlan.buckets(samples: [], bucketCount: 4), [0, 0, 0, 0])
    }

    func testBucketsZeroOrNegativeBucketCountReturnsEmpty() {
        XCTAssertEqual(WaveformPlan.buckets(samples: [0.1, 0.2], bucketCount: 0), [])
        XCTAssertEqual(WaveformPlan.buckets(samples: [0.1, 0.2], bucketCount: -1), [])
    }

    func testBucketsAllSilenceReturnsZeros() {
        let samples: [Float] = [0, 0, 0, 0, 0, 0]
        XCTAssertEqual(WaveformPlan.buckets(samples: samples, bucketCount: 3), [0, 0, 0])
    }

    func testBucketsNormalizesToGlobalPeak() {
        // One sample per bucket: peaks are exactly the (absolute) sample values,
        // normalized against the loudest one (1.0).
        let samples: [Float] = [0.5, -1.0, 0.25]
        XCTAssertEqual(WaveformPlan.buckets(samples: samples, bucketCount: 3), [0.5, 1.0, 0.25])
    }

    func testBucketsTakesMaxAbsPerBucket() {
        // Two samples per bucket: max(abs(x)) wins, not the average.
        let samples: [Float] = [0.1, 0.9, -0.2, 0.3]
        XCTAssertEqual(WaveformPlan.buckets(samples: samples, bucketCount: 2), [0.9 / 0.9, 0.3 / 0.9], accuracy: 0.0001)
    }

    func testBucketsShortInputLeavesUnfilledBucketsZero() {
        // Fewer samples than buckets: only the buckets whose integer-division slice is
        // non-empty get a value, the rest stay 0 rather than crashing.
        let result = WaveformPlan.buckets(samples: [1.0], bucketCount: 5)
        XCTAssertEqual(result.count, 5)
        XCTAssertEqual(result.filter { $0 > 0 }.count, 1)
        XCTAssertEqual(result.last, 1.0)
    }

    // MARK: - sampleRange

    func testSampleRangeBasicMapping() {
        // 2 samples/sec, no leadIn: [0, 10) session seconds → [0, 20) samples.
        let range = WaveformPlan.sampleRange(sessionStart: 0, sessionEnd: 10, micLeadIn: 0,
                                             sampleRate: 2, totalSamples: 1000)
        XCTAssertEqual(range, 0..<20)
    }

    func testSampleRangeNegativeLeadInClampsFileTimeNotLeadIn() {
        // micLeadIn = -2: the mic file's own content starts 2s after session zero, so file
        // time for session [0, 10) is [-2, 8) — the negative half clamps to 0, not the
        // leadIn value itself (per PlayerController's canon).
        let range = WaveformPlan.sampleRange(sessionStart: 0, sessionEnd: 10, micLeadIn: -2,
                                             sampleRate: 2, totalSamples: 1000)
        XCTAssertEqual(range, 0..<16)
    }

    func testSampleRangePositiveLeadInShiftsForward() {
        let range = WaveformPlan.sampleRange(sessionStart: 0, sessionEnd: 5, micLeadIn: 3,
                                             sampleRate: 2, totalSamples: 1000)
        XCTAssertEqual(range, 6..<16)
    }

    func testSampleRangeClampsToTotalSamples() {
        let range = WaveformPlan.sampleRange(sessionStart: 400, sessionEnd: 600, micLeadIn: 0,
                                             sampleRate: 2, totalSamples: 100)
        XCTAssertEqual(range, 100..<100)
    }

    func testSampleRangeDegenerateInputsReturnEmptyRange() {
        XCTAssertEqual(WaveformPlan.sampleRange(sessionStart: 5, sessionEnd: 5, micLeadIn: 0,
                                                sampleRate: 2, totalSamples: 100), 0..<0)
        XCTAssertEqual(WaveformPlan.sampleRange(sessionStart: 0, sessionEnd: 10, micLeadIn: 0,
                                                sampleRate: 0, totalSamples: 100), 0..<0)
        XCTAssertEqual(WaveformPlan.sampleRange(sessionStart: 0, sessionEnd: 10, micLeadIn: 0,
                                                sampleRate: 2, totalSamples: 0), 0..<0)
    }
}

private func XCTAssertEqual(_ expression1: [Float], _ expression2: [Float], accuracy: Float,
                            file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(expression1.count, expression2.count, file: file, line: line)
    for (a, b) in zip(expression1, expression2) {
        XCTAssertEqual(a, b, accuracy: accuracy, file: file, line: line)
    }
}
