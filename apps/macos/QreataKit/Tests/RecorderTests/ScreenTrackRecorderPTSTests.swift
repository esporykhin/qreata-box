import XCTest
import CoreMedia
@testable import Recorder

/// Covers `anchorAndAppendTimes`, the pure PTS math `ScreenTrackRecorderLive.handleVideo`
/// pulls the writer-session anchor and the first appended sample's timestamp from. A prior
/// bug anchored the session at the sample's UNSHIFTED PTS while appending the SHIFTED one —
/// if a pause/resume cycle completed before the very first frame arrived (possible: a static
/// screen can legitimately produce no frames during `awaitFirstFrame()`'s grace period), the
/// first appended sample landed before the writer's anchor and `AVAssetWriter` silently
/// dropped it. These tests pin the fixed contract: anchor and append must always be the same
/// value, for any offset.
final class ScreenTrackRecorderPTSTests: XCTestCase {
    func testAudioBoundaryRejectsLateVideoAndDuplicateFrozenFrame() {
        let time: (Double) -> CMTime = { CMTime(seconds: $0, preferredTimescale: 600) }
        XCTAssertFalse(screenCanAppendPTS(time(4.99), start: time(5), last: time(5)))
        XCTAssertFalse(screenCanAppendPTS(time(5), start: time(5), last: time(5)))
        XCTAssertFalse(screenCanAppendPTS(time(5.01), start: time(0), last: time(5.02)))
        XCTAssertTrue(screenCanAppendPTS(time(5.04), start: time(5), last: time(5)))
        XCTAssertTrue(screenCanAppendPTS(time(5), start: time(5), last: nil))
    }

    func testAnchorAndAppendAreEqualForZeroOffset() {
        let pts = CMTime(seconds: 12.5, preferredTimescale: 600)
        let times = anchorAndAppendTimes(samplePTS: pts, offset: .zero)
        XCTAssertEqual(times.anchor, pts)
        XCTAssertEqual(times.append, pts)
    }

    /// The regression case: a non-zero offset already accumulated (pause/resume completed)
    /// before the first frame — anchor and append must still agree, both shifted back.
    func testAnchorAndAppendAreEqualAndShiftedForNonZeroOffset() {
        let pts = CMTime(seconds: 12.5, preferredTimescale: 600)
        let offset = CMTime(seconds: 3, preferredTimescale: 600)
        let times = anchorAndAppendTimes(samplePTS: pts, offset: offset)
        XCTAssertEqual(times.anchor, times.append)
        XCTAssertEqual(times.anchor, CMTime(seconds: 9.5, preferredTimescale: 600))
    }

    /// As more pauses accumulate (growing offset), the shifted PTS for a fixed sample time
    /// must decrease monotonically — each additional paused second comes straight off the
    /// result, never adds to it.
    func testShiftedPTSIsMonotonicallyDecreasingAsOffsetGrows() {
        let pts = CMTime(seconds: 100, preferredTimescale: 600)
        let offsets = [0.0, 1.0, 5.0, 5.5, 20.0].map { CMTime(seconds: $0, preferredTimescale: 600) }
        let shiftedSeconds = offsets.map { CMTimeGetSeconds(anchorAndAppendTimes(samplePTS: pts, offset: $0).anchor) }
        XCTAssertEqual(shiftedSeconds, shiftedSeconds.sorted(by: >))
        XCTAssertEqual(shiftedSeconds, [100, 99, 95, 94.5, 80])
    }
}
