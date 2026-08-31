import Recorder
import XCTest
@testable import QreataApp

final class RecordingPreflightApprovalCacheTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000)

    func testFreshApprovalMatchesExactConfigurationAndDevices() {
        let fingerprint = makeFingerprint()
        var cache = RecordingPreflightApprovalCache(validityInterval: 900)
        cache.approve(fingerprint, at: now)

        XCTAssertTrue(cache.isFresh(for: fingerprint, now: now.addingTimeInterval(899)))
        XCTAssertFalse(cache.isFresh(for: makeFingerprint(cameraID: "other"),
                                     now: now.addingTimeInterval(1)))
    }

    func testApprovalExpiresAndRejectsClockRollback() {
        let fingerprint = makeFingerprint()
        var cache = RecordingPreflightApprovalCache(validityInterval: 900)
        cache.approve(fingerprint, at: now)

        XCTAssertFalse(cache.isFresh(for: fingerprint, now: now.addingTimeInterval(901)))
        XCTAssertFalse(cache.isFresh(for: fingerprint, now: now.addingTimeInterval(-1)))
    }

    func testInvalidateRemovesApproval() {
        let fingerprint = makeFingerprint()
        var cache = RecordingPreflightApprovalCache()
        cache.approve(fingerprint, at: now)

        cache.invalidate()

        XCTAssertFalse(cache.isFresh(for: fingerprint, now: now))
    }

    private func makeFingerprint(cameraID: String? = "camera") -> RecordingPreflightFingerprint {
        RecordingPreflightFingerprint(configuration: RecordingConfiguration(captureCamera: true,
                                                                             captureMic: true),
                                      cameraID: cameraID,
                                      microphoneID: "microphone")
    }
}
