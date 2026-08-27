import XCTest
@testable import QreataApp

final class SelfPreviewLifecycleTests: XCTestCase {
    func testStopRequiresTeardownForAnInFlightPreviewStart() {
        var lifecycle = SelfPreviewLifecycle()
        let start = lifecycle.beginStart()

        lifecycle.stop()

        XCTAssertTrue(lifecycle.shouldTearDown(completedStartGeneration: start))
    }

    func testRecordingHandoffKeepsAnInFlightPreviewStartWarm() {
        var lifecycle = SelfPreviewLifecycle()
        let start = lifecycle.beginStart()

        XCTAssertTrue(lifecycle.releaseForRecording())

        XCTAssertFalse(lifecycle.shouldTearDown(completedStartGeneration: start))
    }

    func testRepeatedRecordingHandoffDoesNotClaimRecordingFrameHandler() {
        var lifecycle = SelfPreviewLifecycle()
        _ = lifecycle.beginStart()

        XCTAssertTrue(lifecycle.releaseForRecording())
        XCTAssertFalse(lifecycle.releaseForRecording())
    }

    func testLateStopAfterRecordingHandoffDoesNotOwnHubTeardown() {
        var lifecycle = SelfPreviewLifecycle()
        _ = lifecycle.beginStart()
        _ = lifecycle.releaseForRecording()

        XCTAssertFalse(lifecycle.stop())
    }

    func testCurrentPreviewStartNeverTearsDownItsOwnSession() {
        var lifecycle = SelfPreviewLifecycle()
        let start = lifecycle.beginStart()

        XCTAssertFalse(lifecycle.shouldTearDown(completedStartGeneration: start))
    }

    func testNewPreviewRequestSupersedesAnEarlierStoppedRequest() {
        var lifecycle = SelfPreviewLifecycle()
        let firstStart = lifecycle.beginStart()
        lifecycle.stop()
        _ = lifecycle.beginStart()

        XCTAssertFalse(lifecycle.shouldTearDown(completedStartGeneration: firstStart))
    }

    func testActionStartsOnlyForExplicitIdlePreview() {
        XCTAssertEqual(SelfPreviewAction.resolve(phase: .idle, cameraEnabled: true, previewEnabled: true),
                       .start)
        XCTAssertEqual(SelfPreviewAction.resolve(phase: .idle, cameraEnabled: true, previewEnabled: false),
                       .stop)
        XCTAssertEqual(SelfPreviewAction.resolve(phase: .idle, cameraEnabled: false, previewEnabled: true),
                       .stop)
    }

    func testActionHandsCameraToPreparingOrRecordingAndStopsForError() {
        XCTAssertEqual(SelfPreviewAction.resolve(phase: .preparing, cameraEnabled: true, previewEnabled: true),
                       .releaseForRecording)
        XCTAssertEqual(SelfPreviewAction.resolve(phase: .recording(started: Date()), cameraEnabled: true,
                                                 previewEnabled: true), .releaseForRecording)
        XCTAssertEqual(SelfPreviewAction.resolve(phase: .error("failed"), cameraEnabled: true,
                                                 previewEnabled: true), .stop)
    }
}
