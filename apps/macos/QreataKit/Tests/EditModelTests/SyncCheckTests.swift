import XCTest
@testable import EditModel

/// Exercises `SyncCheck` against the REAL numbers from `20260812-111043.qreataproj` (see
/// `qreata-smoke sync-check`'s doc comment / the perf task's evidence) — this is the
/// live-repro'd desync bug: the camera started late enough, and stopped early enough
/// relative to the session, that the timeline's mapped range for it runs past the actual
/// camera.mp4 duration.
final class SyncCheckTests: XCTestCase {
    private func realManifest() -> ProjectManifest {
        ProjectManifest(version: 1, createdAt: "2026-08-12T08:11:11Z",
                        screenFile: "screen.mp4", cameraFile: "camera.mp4", micFile: "mic.m4a",
                        cursorFile: "cursor.json",
                        durationSeconds: 10.494535083333176,
                        width: 3456, height: 2160, fps: 30,
                        screenStartHostTime: 29441.73122995834,
                        cameraStartHostTime: 29455.066179791673,
                        micStartHostTime: 29455.78960604167,
                        sessionStartHostTime: 29455.790002291673)
    }

    func testScreenTrackHasLargeLeadInAndFitsWithinItsLongerFile() {
        let manifest = realManifest()
        let fileDurations: [String: Double?] = ["screen.mp4": 25.626542, "camera.mp4": 8.263350, "mic.m4a": 10.794667]
        let rows = SyncCheck.rows(manifest: manifest, fileDurations: fileDurations)
        guard let screen = rows.first(where: { $0.name == "screen.mp4" }) else {
            return XCTFail("expected a screen.mp4 row")
        }
        XCTAssertEqual(screen.leadIn!, 14.058772, accuracy: 0.001)
        XCTAssertEqual(screen.mappedRangeStart, 14.058772, accuracy: 0.001)
        XCTAssertEqual(screen.mappedRangeEnd, 24.553307, accuracy: 0.001)
        XCTAssertFalse(screen.exceedsFileDuration, "24.55s mapped end must fit inside the 25.63s file")
    }

    func testMicTrackHasZeroLeadInAndFitsWithinItsFile() {
        let manifest = realManifest()
        let fileDurations: [String: Double?] = ["screen.mp4": 25.626542, "camera.mp4": 8.263350, "mic.m4a": 10.794667]
        let rows = SyncCheck.rows(manifest: manifest, fileDurations: fileDurations)
        guard let mic = rows.first(where: { $0.name == "mic.m4a" }) else {
            return XCTFail("expected a mic.m4a row")
        }
        XCTAssertEqual(mic.leadIn!, 0, accuracy: 0.001)
        XCTAssertEqual(mic.mappedRangeEnd, manifest.durationSeconds, accuracy: 0.001)
        XCTAssertFalse(mic.exceedsFileDuration)
    }

    /// The actual bug: camera started 0.72s before session zero (small lead-in), but
    /// camera.mp4 itself is only 8.26s long — well short of the 10.49s session, let alone
    /// `mappedRangeEnd` (~11.22s). This is the "content shorter than the session" case the
    /// perf task's `PlayerController.diagnostics: cameraRate=0.0` log line pointed at.
    func testCameraTrackMappedRangeExceedsItsShorterFile() {
        let manifest = realManifest()
        let fileDurations: [String: Double?] = ["screen.mp4": 25.626542, "camera.mp4": 8.263350, "mic.m4a": 10.794667]
        let rows = SyncCheck.rows(manifest: manifest, fileDurations: fileDurations)
        guard let camera = rows.first(where: { $0.name == "camera.mp4" }) else {
            return XCTFail("expected a camera.mp4 row")
        }
        XCTAssertEqual(camera.leadIn!, 0.723822, accuracy: 0.001)
        XCTAssertEqual(camera.mappedRangeEnd, 11.218357, accuracy: 0.001)
        XCTAssertTrue(camera.exceedsFileDuration, "11.22s mapped end must NOT fit inside the 8.26s camera file")
    }

    func testUnknownFileDurationIsNeverFlagged() {
        let manifest = realManifest()
        let rows = SyncCheck.rows(manifest: manifest, fileDurations: [:])
        XCTAssertTrue(rows.allSatisfy { !$0.exceedsFileDuration })
        XCTAssertTrue(rows.allSatisfy { $0.fileDurationSeconds == nil })
    }

    func testNegativeLeadInIsNotClampedButMappedRangeStartIs() {
        // A track that starts AFTER session zero has a negative leadIn (real, documented
        // behavior — see `PlayerController`'s timebase doc comment) but the mapped file
        // range must still start at 0, not go negative.
        let manifest = ProjectManifest(version: 1, createdAt: "t", screenFile: "screen.mp4",
                                       cameraFile: "camera.mp4", micFile: nil, cursorFile: nil,
                                       durationSeconds: 5, width: 100, height: 100, fps: 30,
                                       screenStartHostTime: 0, cameraStartHostTime: 2,
                                       micStartHostTime: nil, sessionStartHostTime: 0)
        let rows = SyncCheck.rows(manifest: manifest, fileDurations: [:])
        guard let camera = rows.first(where: { $0.name == "camera.mp4" }) else {
            return XCTFail("expected a camera.mp4 row")
        }
        XCTAssertEqual(camera.leadIn, -2)
        XCTAssertEqual(camera.mappedRangeStart, 0)
        XCTAssertEqual(camera.mappedRangeEnd, 5)
    }

    func testMissingHostTimeAnchorsYieldNilLeadInAndZeroOffsetMapping() {
        let manifest = ProjectManifest(version: 1, createdAt: "t", screenFile: "screen.mp4",
                                       cameraFile: nil, micFile: nil, cursorFile: nil,
                                       durationSeconds: 5, width: 100, height: 100, fps: 30)
        let rows = SyncCheck.rows(manifest: manifest, fileDurations: [:])
        XCTAssertEqual(rows.count, 1)
        XCTAssertNil(rows[0].leadIn)
        XCTAssertEqual(rows[0].mappedRangeStart, 0)
        XCTAssertEqual(rows[0].mappedRangeEnd, 5)
    }
}
