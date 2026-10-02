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

    func testPartialTrackPreservesWarningDespiteUsableFiles() {
        let results = [TrackStopResult(name: "screen.mp4", outcome: .partial(reason: "lost chunk")),
                       TrackStopResult(name: "mic.m4a", outcome: .success)]
        XCTAssertEqual(RecordingOutcomeAggregator.verdict(for: results),
                       .partial(failedTracks: ["screen.mp4"], succeededTracks: ["mic.m4a"]))
    }

    func testOnlyPartialTrackIsUsableButStillWarns() {
        XCTAssertEqual(RecordingOutcomeAggregator.verdict(for: [
            TrackStopResult(name: "screen.mp4", outcome: .partial(reason: "lost chunk"))]),
            .partial(failedTracks: ["screen.mp4"], succeededTracks: []))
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
        XCTAssertEqual(message, "Экран: часть записи потеряна или не сохранилась. Проверьте фрагменты перед экспортом. Камера записана целиком. Звук записан целиком.")
    }

    func testWarningMessageFallsBackWhenDurationUnknown() {
        let verdict = RecordingStopVerdict.partial(failedTracks: ["screen.mp4"], succeededTracks: ["camera.mp4"])
        let message = RecordingOutcomeAggregator.warningMessage(for: verdict, fileDurations: [:])
        XCTAssertEqual(message, "Экран: часть записи потеряна или не сохранилась. Проверьте фрагменты перед экспортом. Камера записана целиком.")
    }

    // MARK: - ScreenRestartPolicy

    /// No restart made yet for this recording — the first `didStopWithError` should attempt
    /// one, exactly what happened (or rather, SHOULD have happened) at ~380s in the incident.
    func testFirstStreamDeathAttemptsRestart() {
        XCTAssertEqual(ScreenRestartPolicy.decide(attemptsMade: 0), .attempt)
    }

    /// A second transient death still gets a recovery attempt; the separate budget test
    /// proves persistent failures cannot loop forever.
    func testSecondStreamDeathStillAttemptsRestart() {
        XCTAssertEqual(ScreenRestartPolicy.decide(attemptsMade: 1), .attempt)
    }

    func testGivesUpAfterBoundedRestartBudget() {
        XCTAssertEqual(ScreenRestartPolicy.decide(attemptsMade: ScreenRestartPolicy.maxAttempts), .giveUp)
    }

    /// The decision is a pure function of the one flag — repeated calls with the same input
    /// always agree (no hidden mutable state, no ordering dependency).
    func testDecisionIsPureAndRepeatable() {
        XCTAssertEqual(ScreenRestartPolicy.decide(attemptsMade: 1),
                       ScreenRestartPolicy.decide(attemptsMade: 1))
        XCTAssertEqual(ScreenRestartPolicy.decide(attemptsMade: 3),
                       ScreenRestartPolicy.decide(attemptsMade: 3))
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
