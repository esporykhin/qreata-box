import XCTest
@testable import Recorder

/// Covers `CaptureGraphLock` — the pure state machine behind the structural
/// immutability guard for `CameraSessionHubLive`'s shared `AVCaptureSession` (see its
/// own doc comment for the confirmed root cause this protects against: toggling the
/// camera bubble's virtual-background effect used to construct a fresh
/// `AVCaptureVideoPreviewLayer(session:)` mid-recording, silently finalizing the movie
/// output). No AVFoundation/camera hardware involved — this only tests the lock/decision
/// logic itself.
final class CaptureGraphLockTests: XCTestCase {
    func testMayMutateIsTrueBeforeAnyLock() {
        let lock = CaptureGraphLock()
        XCTAssertTrue(lock.mayMutate)
        XCTAssertFalse(lock.isRecording)
    }

    func testLockForRecordingRefusesFurtherMutation() {
        var lock = CaptureGraphLock()
        lock.lockForRecording()
        XCTAssertTrue(lock.isRecording)
        XCTAssertFalse(lock.mayMutate)
    }

    func testUnlockAfterRecordingRestoresMutability() {
        var lock = CaptureGraphLock()
        lock.lockForRecording()
        lock.unlockAfterRecording()
        XCTAssertFalse(lock.isRecording)
        XCTAssertTrue(lock.mayMutate)
    }

    /// `unlockAfterRecording()` must be safe to call even when never locked —
    /// `CameraTrackRecorderLive.cleanUpAfterStartFailure` calls it unconditionally on every
    /// start failure, including ones that occur before `lockGraphForRecording()` ever ran.
    func testUnlockAfterRecordingIsIdempotentWhenNeverLocked() {
        var lock = CaptureGraphLock()
        lock.unlockAfterRecording()
        XCTAssertTrue(lock.mayMutate)
    }

    /// Mirrors the exact sequence a real recording goes through: locked for its whole
    /// duration, unlocked only once `stop()` completes — an effect toggle arriving anywhere
    /// in between must see `mayMutate == false`.
    func testLockPersistsAcrossMultipleMutationChecksUntilExplicitlyUnlocked() {
        var lock = CaptureGraphLock()
        lock.lockForRecording()
        XCTAssertFalse(lock.mayMutate)
        XCTAssertFalse(lock.mayMutate, "a second effect toggle mid-recording must still be refused")
        lock.unlockAfterRecording()
        XCTAssertTrue(lock.mayMutate)
    }
}

/// The "graph immutability" proof at the hub level requested for this fix: exercises
/// `CameraSessionHubLive.assertGraphMutationAllowed(_:)` — the exact choke point
/// `reconfigure()` and `stop()` call before touching `AVCaptureSession` at all — through the
/// hub's own public lock/unlock API, with no real camera hardware or AVFoundation session
/// mutation involved. This proves an effect toggle (or any other caller) that tries to
/// mutate the graph while `CameraTrackRecorderLive.beginRecording` has locked it for an
/// in-progress recording is refused, not silently allowed through.
@MainActor
final class CameraSessionHubGraphImmutabilityTests: XCTestCase {
    override func tearDown() {
        // Reset shared singleton state so this test can never leak a locked graph into a
        // later test that happens to touch the same `.shared` instance.
        CameraSessionHubLive.shared.unlockGraphForRecording()
        super.tearDown()
    }

    func testCameraSessionHubRefusesGraphMutationWhileRecording() {
        let hub = CameraSessionHubLive.shared

        XCTAssertTrue(hub.assertGraphMutationAllowed("probe"),
                      "graph mutation must be allowed before any recording locks it")

        hub.lockGraphForRecording()
        XCTAssertFalse(hub.assertGraphMutationAllowed("probe"),
                       "an effect toggle (or any other caller) must be refused while a recording is in progress")
        // A second attempt (mirrors cycling the background effect nil -> blur -> color
        // mid-recording) must be refused every time, not just once.
        XCTAssertFalse(hub.assertGraphMutationAllowed("probe"))

        hub.unlockGraphForRecording()
        XCTAssertTrue(hub.assertGraphMutationAllowed("probe"),
                      "graph mutation must be allowed again once the recording has stopped")
    }
}
