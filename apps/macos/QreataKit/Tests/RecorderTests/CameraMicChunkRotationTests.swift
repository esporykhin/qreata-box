import CoreMedia
import XCTest
@testable import Recorder

final class CameraMicChunkRotationTests: XCTestCase {
    func testCameraWriterRotatesAtFiveSecondsWithoutCaptureGraphDecision() {
        let start = CMTime(seconds: 7, preferredTimescale: 600)
        XCTAssertFalse(CameraChunkRotationPolicy.shouldRotate(
            chunkStartPTS: start, incomingPTS: CMTime(seconds: 11.999, preferredTimescale: 600)))
        XCTAssertTrue(CameraChunkRotationPolicy.shouldRotate(
            chunkStartPTS: start, incomingPTS: CMTime(seconds: 12, preferredTimescale: 600)))
    }

    func testMicrophoneWriterRotatesAtFiveSecondsOfSampleTimeline() {
        let start = CMTime(seconds: 0, preferredTimescale: 48_000)
        XCTAssertFalse(MicChunkRotationPolicy.shouldRotate(
            chunkStartPTS: start, incomingPTS: CMTime(seconds: 4.999, preferredTimescale: 48_000)))
        XCTAssertTrue(MicChunkRotationPolicy.shouldRotate(
            chunkStartPTS: start, incomingPTS: CMTime(seconds: 5, preferredTimescale: 48_000)))
    }

    func testCameraPauseRebasePreservesOneNaturalFrameInterval() {
        let last = CMTime(seconds: 10, preferredTimescale: 600)
        let frame = CMTime(value: 20, timescale: 600) // 1/30 second
        let resumed = CMTime(seconds: 100, preferredTimescale: 600)
        let offset = cameraPauseRebasedOffset(existingOffset: .zero, lastRawPTS: last,
                                              lastSampleDuration: frame, resumedRawPTS: resumed)
        XCTAssertEqual(CMTimeGetSeconds(CMTimeSubtract(resumed, offset)),
                       CMTimeGetSeconds(CMTimeAdd(last, frame)), accuracy: 0.0001)
    }
}
