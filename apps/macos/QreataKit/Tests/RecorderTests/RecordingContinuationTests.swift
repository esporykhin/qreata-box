import XCTest
@testable import Recorder

/// Covers `RecordingContinuation.continuationURL(for:attempt:)` — pure filename math for
/// `CameraTrackRecorderLive.attemptAnomalyRestart`'s self-heal path (an unrequested
/// mid-recording finalize tries to keep capturing into a fresh file rather than just losing
/// everything after that point). No I/O, no AVFoundation.
final class RecordingContinuationTests: XCTestCase {
    func testContinuationURLInsertsSuffixBeforeExtension() {
        let base = URL(fileURLWithPath: "/tmp/project/camera.mp4")
        let result = RecordingContinuation.continuationURL(for: base, attempt: 1)
        XCTAssertEqual(result.path, "/tmp/project/camera-continued-1.mp4")
    }

    func testContinuationURLIncrementsPerAttempt() {
        let base = URL(fileURLWithPath: "/tmp/project/camera.mp4")
        let first = RecordingContinuation.continuationURL(for: base, attempt: 1)
        let second = RecordingContinuation.continuationURL(for: base, attempt: 2)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(second.lastPathComponent, "camera-continued-2.mp4")
    }

    func testContinuationURLHandlesMissingExtension() {
        let base = URL(fileURLWithPath: "/tmp/project/camera")
        let result = RecordingContinuation.continuationURL(for: base, attempt: 1)
        XCTAssertEqual(result.lastPathComponent, "camera-continued-1")
    }

    func testContinuationURLPreservesDirectory() {
        let base = URL(fileURLWithPath: "/Users/evgeny/Movies/QreataProjects/take.mp4")
        let result = RecordingContinuation.continuationURL(for: base, attempt: 3)
        XCTAssertEqual(result.deletingLastPathComponent().path, "/Users/evgeny/Movies/QreataProjects")
    }

    func testCameraRestartPolicyAllowsOneRestart() {
        XCTAssertEqual(CameraRestartPolicy.decide(attemptsSoFar: 0), .attempt(number: 1))
    }

    func testCameraRestartPolicyGivesUpAfterOneRestart() {
        XCTAssertEqual(CameraRestartPolicy.decide(attemptsSoFar: 1), .giveUp)
        XCTAssertEqual(CameraRestartPolicy.decide(attemptsSoFar: 42), .giveUp)
    }
}
