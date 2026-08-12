import XCTest
@testable import EditModel

/// Exercises `TrackPlaybackClamp` against the real numbers behind the confirmed
/// camera-bubble-freeze bug: `20260812-121531.qreataproj`'s `camera.mp4` is only 1.13287s
/// long (`ffprobe`-confirmed), reproduced with an isolated `AVPlayer` — no compositor, no
/// video output — seeking/`playImmediately`-ing past that duration silently drops `rate`
/// to 0 within about a second (`AVPlayer`'s default `actionAtItemEnd == .pause`), which
/// reads exactly like an unexplained stall unless the caller knows ahead of time that the
/// track's content is exhausted at that position.
final class TrackPlaybackClampTests: XCTestCase {
    private let realCameraDuration = 1.132870
    private let realCameraLeadIn = 0.644 // from `qreata-smoke sync-check` on the same project

    func testWithinContentIsNotExhaustedAndFileTimeMatchesSessionPlusLeadIn() {
        let target = TrackPlaybackClamp.target(sessionSource: 0.2, leadIn: realCameraLeadIn, duration: realCameraDuration)
        XCTAssertFalse(target.exhausted)
        XCTAssertEqual(target.fileTime, 0.844, accuracy: 0.0001)
    }

    func testPastContentEndIsExhaustedAndFileTimeClampsToDuration() {
        // Session position that, unclamped, would map to 8.887s of camera file time — the
        // exact "mappedRangeEnd" `qreata-smoke sync-check` reports as DESYNC for this
        // project — but the file is only 1.13287s long.
        let target = TrackPlaybackClamp.target(sessionSource: 8.243, leadIn: realCameraLeadIn, duration: realCameraDuration)
        XCTAssertTrue(target.exhausted)
        XCTAssertEqual(target.fileTime, realCameraDuration, accuracy: 0.0001)
    }

    func testExactlyAtDurationCountsAsExhausted() {
        let target = TrackPlaybackClamp.target(sessionSource: realCameraDuration - realCameraLeadIn,
                                                leadIn: realCameraLeadIn, duration: realCameraDuration)
        XCTAssertTrue(target.exhausted)
        XCTAssertEqual(target.fileTime, realCameraDuration, accuracy: 0.0001)
    }

    func testUnknownDurationIsNeverExhausted() {
        // Preserves old (pre-fix) behavior for a duration that hasn't been probed yet, or
        // failed to probe — never block/alter playback over something we don't know.
        let target = TrackPlaybackClamp.target(sessionSource: 100, leadIn: 0, duration: nil)
        XCTAssertFalse(target.exhausted)
        XCTAssertEqual(target.fileTime, 100)
    }

    func testNegativeLeadInIsNotClampedButFinalFileTimeIs() {
        // `leadIn` itself may legitimately be negative (track started after session zero) —
        // only the final file time is clamped to >= 0.
        let target = TrackPlaybackClamp.target(sessionSource: 1, leadIn: -5, duration: 10)
        XCTAssertFalse(target.exhausted)
        XCTAssertEqual(target.fileTime, 0)
    }

    func testShortCameraFromOtherRealProjectIsExhaustedNearSessionEnd() {
        // `20260812-111043.qreataproj`'s numbers (see `SyncCheckTests`): camera.mp4 is
        // 8.263350s, leadIn +0.723822s, session duration 10.494535s — mapped range end
        // 11.218357s exceeds the file, so playback late in the session must be exhausted.
        let leadIn = 0.723822
        let duration = 8.263350
        let target = TrackPlaybackClamp.target(sessionSource: 10.494535, leadIn: leadIn, duration: duration)
        XCTAssertTrue(target.exhausted)
        XCTAssertEqual(target.fileTime, duration, accuracy: 0.0001)

        let earlyTarget = TrackPlaybackClamp.target(sessionSource: 1.0, leadIn: leadIn, duration: duration)
        XCTAssertFalse(earlyTarget.exhausted)
        XCTAssertEqual(earlyTarget.fileTime, 1.723822, accuracy: 0.0001)
    }
}
