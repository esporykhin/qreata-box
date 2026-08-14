import XCTest
@testable import EditModel

/// Exercises `AnchorCorrection` against the REAL numbers from `20260812-145046.qreataproj`
/// (a clean, simultaneous stop across every track — see `AnchorCorrection`'s doc comment
/// and `MicTrackRecorderLive.stop()`/`CameraTrackRecorderLive`'s cross-check for how this
/// feeds back into corrected/logged anchors). `sessionStartHostTime = 42430.685`,
/// `durationSeconds = 25.703` → `stopHostTime = sessionStartHostTime + durationSeconds =
/// 42456.388` (a clean stop happens at essentially the same host-clock moment for every
/// track, including the session itself).
final class AnchorCorrectionTests: XCTestCase {
    private let stopHostTime = 42430.685 + 25.703 // 42456.388

    /// mic.m4a: claimed anchor 42428.505, actual (probed) file duration 27.433s. The claimed
    /// anchor was stamped ~0.45s too early — exactly the audible desync measured live.
    func testMicAnchorCorrectionMatchesMeasuredDesync() {
        let result = AnchorCorrection.correct(claimedAnchor: 42428.505, stopHostTime: stopHostTime,
                                              fileDurationSeconds: 27.433)
        XCTAssertEqual(result.correctedAnchor, 42428.955, accuracy: 0.001)
        XCTAssertEqual(result.deltaSeconds, 0.450, accuracy: 0.001)
    }

    /// camera.mp4: claimed anchor 42429.512, actual (probed) file duration 22.591s. The
    /// claimed anchor was stamped ~4.29s too early — the same measured desync `sync-check`
    /// flagged for this project.
    func testCameraAnchorCorrectionMatchesMeasuredDesync() {
        let result = AnchorCorrection.correct(claimedAnchor: 42429.512, stopHostTime: stopHostTime,
                                              fileDurationSeconds: 22.591)
        XCTAssertEqual(result.correctedAnchor, 42433.797, accuracy: 0.001)
        XCTAssertEqual(result.deltaSeconds, 4.285, accuracy: 0.001)
    }

    /// screen.mp4 was measured as the correct/accurate track (`ScreenTrackRecorderLive`
    /// anchors from the actual first-frame PTS already) — its claimed anchor and the
    /// post-hoc estimate should land very close together, near-zero delta.
    func testScreenAnchorCorrectionIsNearZeroDeltaOnTheAccurateTrack() {
        let result = AnchorCorrection.correct(claimedAnchor: 42428.997, stopHostTime: stopHostTime,
                                              fileDurationSeconds: 27.665)
        XCTAssertEqual(result.correctedAnchor, 42428.723, accuracy: 0.001)
        XCTAssertEqual(result.deltaSeconds, -0.274, accuracy: 0.001)
    }

    /// A perfectly accurate claimed anchor round-trips to a zero delta.
    func testExactAnchorYieldsZeroDelta() {
        let result = AnchorCorrection.correct(claimedAnchor: 100.0, stopHostTime: 130.0, fileDurationSeconds: 30.0)
        XCTAssertEqual(result.correctedAnchor, 100.0, accuracy: 0.0001)
        XCTAssertEqual(result.deltaSeconds, 0.0, accuracy: 0.0001)
    }

    func testPauseDurationIsExcludedFromCorrectedAnchor() {
        let result = AnchorCorrection.correct(claimedAnchor: 100, stopHostTime: 280,
                                              fileDurationSeconds: 30,
                                              inactiveDurationSeconds: 150)
        XCTAssertEqual(result.correctedAnchor, 100, accuracy: 0.0001)
        XCTAssertEqual(result.deltaSeconds, 0, accuracy: 0.0001)
    }
}
