import XCTest
@testable import Recorder

/// Covers `RecordingOutcomeAggregator` — the pure verdict/message math behind the fix for
/// the real 2026-08-13 incident: a 15.6-minute recording where the screen's SCStream died
/// at ~380s (`RecordingSession.stop: screen.mp4 failed: writerFailed("stream stopped: ...")`)
/// but camera.mp4 (935.6s) and mic.m4a (936.6s) recorded the full session. The old code let
/// that single thrown error collapse the whole recording into a reported total failure; these
/// tests fix the real numbers from that incident as fixtures so the aggregation can never
/// regress back to that behavior.
final class RecordingOutcomeTests: XCTestCase {
    // MARK: - verdict(for:)

    func testAllSuccessYieldsSuccessVerdict() {
        let results = [
            TrackStopResult(name: "screen.mp4", outcome: .success),
            TrackStopResult(name: "camera.mp4", outcome: .success),
            TrackStopResult(name: "mic.m4a", outcome: .success)
        ]
        XCTAssertEqual(RecordingOutcomeAggregator.verdict(for: results), .success)
    }

    /// The incident's exact shape: screen failed (its `stop()` threw), camera+mic succeeded.
    func testIncidentShapeYieldsPartialVerdict() {
        let results = [
            TrackStopResult(name: "screen.mp4", outcome: .failed(reason: "stream stopped: Система остановила трансляцию")),
            TrackStopResult(name: "camera.mp4", outcome: .success),
            TrackStopResult(name: "mic.m4a", outcome: .success)
        ]
        XCTAssertEqual(RecordingOutcomeAggregator.verdict(for: results),
                       .partial(failedTracks: ["screen.mp4"], succeededTracks: ["camera.mp4", "mic.m4a"]))
    }

    /// A `.partial` track outcome (usable file, non-fatal warning — e.g. a successful
    /// mid-recording restart still leaves a `recordingWarning` from before it recovered)
    /// counts as "succeeded" for the verdict: there IS a usable file for that track.
    func testPartialTrackOutcomeCountsAsSucceededForVerdict() {
        let results = [
            TrackStopResult(name: "screen.mp4", outcome: .partial(reason: "stream stopped: transient")),
            TrackStopResult(name: "camera.mp4", outcome: .success),
            TrackStopResult(name: "mic.m4a", outcome: .success)
        ]
        XCTAssertEqual(RecordingOutcomeAggregator.verdict(for: results), .success)
    }

    func testNoUsableTracksYieldsTotalFailure() {
        let results = [
            TrackStopResult(name: "screen.mp4", outcome: .failed(reason: "writer failed"))
        ]
        guard case .totalFailure(let reason) = RecordingOutcomeAggregator.verdict(for: results) else {
            return XCTFail("expected totalFailure")
        }
        XCTAssertTrue(reason.contains("screen.mp4"))
        XCTAssertTrue(reason.contains("writer failed"))
    }

    func testMultipleFailedTracksWithOneSuccessIsStillPartial() {
        let results = [
            TrackStopResult(name: "screen.mp4", outcome: .failed(reason: "stop timeout")),
            TrackStopResult(name: "camera.mp4", outcome: .failed(reason: "stop timeout")),
            TrackStopResult(name: "mic.m4a", outcome: .success)
        ]
        XCTAssertEqual(RecordingOutcomeAggregator.verdict(for: results),
                       .partial(failedTracks: ["screen.mp4", "camera.mp4"], succeededTracks: ["mic.m4a"]))
    }

    func testEmptyResultsYieldsSuccessVerdict() {
        XCTAssertEqual(RecordingOutcomeAggregator.verdict(for: []), .success)
    }

    // MARK: - warningMessage(for:fileDurations:)

    func testWarningMessageIsNilForSuccessVerdict() {
        XCTAssertNil(RecordingOutcomeAggregator.warningMessage(for: .success))
    }

    func testWarningMessageIsNilForTotalFailureVerdict() {
        XCTAssertNil(RecordingOutcomeAggregator.warningMessage(for: .totalFailure(reason: "nothing usable")))
    }

    /// The incident's real numbers: screen stopped at 379.98s (≈ 6:20), camera 935.6s and
    /// mic 936.6s both ran the full session.
    func testWarningMessageNamesPartialScreenDurationUsingRealIncidentNumbers() {
        let verdict = RecordingStopVerdict.partial(failedTracks: ["screen.mp4"],
                                                    succeededTracks: ["camera.mp4", "mic.m4a"])
        let fileDurations: [String: Double?] = [
            "screen.mp4": 379.98,
            "camera.mp4": 935.6,
            "mic.m4a": 936.6
        ]
        let message = RecordingOutcomeAggregator.warningMessage(for: verdict, fileDurations: fileDurations)
        XCTAssertEqual(message, "Экран записался только до 6:20 — запись прервалась. Камера записана целиком. Звук записан целиком.")
    }

    func testWarningMessageFallsBackWhenDurationUnknown() {
        let verdict = RecordingStopVerdict.partial(failedTracks: ["screen.mp4"], succeededTracks: ["camera.mp4"])
        let message = RecordingOutcomeAggregator.warningMessage(for: verdict, fileDurations: [:])
        XCTAssertEqual(message, "Экран: запись прервалась. Камера записана целиком.")
    }

    // MARK: - ScreenRestartPolicy (the "ONE automatic restart" decision state machine)

    /// No restart made yet for this recording — the first `didStopWithError` should attempt
    /// one, exactly what happened (or rather, SHOULD have happened) at ~380s in the incident.
    func testFirstStreamDeathAttemptsRestart() {
        XCTAssertEqual(ScreenRestartPolicy.decide(hasAttemptedRestart: false), .attempt)
    }

    /// A second stream death — whether the restarted stream itself died again, or the first
    /// restart attempt failed outright — must never trigger a second restart. This is the
    /// "ONE automatic restart" budget from the spec: unbounded retries risk looping forever
    /// against a systemic cause (e.g. the display staying asleep) instead of just leaving the
    /// track partial and letting camera/mic keep going.
    func testSecondStreamDeathGivesUp() {
        XCTAssertEqual(ScreenRestartPolicy.decide(hasAttemptedRestart: true), .giveUp)
    }

    /// The decision is a pure function of the one flag — repeated calls with the same input
    /// always agree (no hidden mutable state, no ordering dependency).
    func testDecisionIsPureAndRepeatable() {
        XCTAssertEqual(ScreenRestartPolicy.decide(hasAttemptedRestart: false),
                       ScreenRestartPolicy.decide(hasAttemptedRestart: false))
        XCTAssertEqual(ScreenRestartPolicy.decide(hasAttemptedRestart: true),
                       ScreenRestartPolicy.decide(hasAttemptedRestart: true))
    }

    // MARK: - RecordingContinuation naming (screen's restart file, shared with camera's)

    /// `ScreenTrackRecorderLive.handleStreamDeathMidRecording` restarts into
    /// `RecordingContinuation.continuationURL(for:attempt: 1)` — same pure filename math
    /// `CameraTrackRecorderLive` already uses for its own anomaly-restart path (see
    /// `RecordingContinuationTests`). `screen.mp4` + attempt 1 must land next to the
    /// original file, not collide with it.
    func testScreenContinuationURLNamingMatchesSharedConvention() {
        let original = URL(fileURLWithPath: "/tmp/project/screen.mp4")
        let result = RecordingContinuation.continuationURL(for: original, attempt: 1)
        XCTAssertEqual(result.lastPathComponent, "screen-continued-1.mp4")
        XCTAssertEqual(result.deletingLastPathComponent(), original.deletingLastPathComponent())
        XCTAssertNotEqual(result, original)
    }
}
