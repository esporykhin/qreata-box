import XCTest
@testable import EditModel

/// Exercises `SyncCheck` against the REAL numbers from `20260812-111043.qreataproj` (see
/// `qreata-smoke sync-check`'s doc comment / the perf task's evidence) — this is the
/// live-repro'd desync bug: the camera started late enough, and stopped early enough
/// relative to the session, that the timeline's mapped range for it runs past the actual
/// camera.mp4 duration.
final class SyncCheckTests: XCTestCase {
    func testModernChunkRowsRejectMissingFilesAndShortMedia() {
        var manifest = ProjectManifest.standard(duration: 10, width: 100, height: 100, fps: 30,
                                                hasCamera: false, hasMic: false, hasCursor: false,
                                                now: "now")
        manifest.mediaTracks = [MediaTrackDescriptor(role: .screen, chunks: [
            MediaChunkDescriptor(relativePath: "a.mp4", sequence: 0, sessionStart: 0,
                                 sessionEnd: 5, mediaDuration: 5, state: .sealed),
            MediaChunkDescriptor(relativePath: "b.mp4", sequence: 1, sessionStart: 5,
                                 sessionEnd: 10, mediaDuration: 5, state: .sealed)
        ])]

        let rows = SyncCheck.chunkRows(manifest: manifest, fileDurations: ["a.mp4": 5, "b.mp4": nil])

        XCTAssertFalse(rows[0].exceedsMediaDuration)
        XCTAssertTrue(rows[0].fileReadable)
        XCTAssertTrue(rows[1].exceedsMediaDuration)
        XCTAssertFalse(rows[1].fileReadable)
    }

    func testModernCoverageRejectsInternalGapAndAcceptsContinuousChunks() {
        var manifest = ProjectManifest.standard(duration: 10, width: 100, height: 100, fps: 30,
                                                hasCamera: false, hasMic: false, hasCursor: false,
                                                now: "now")
        manifest.mediaTracks = [MediaTrackDescriptor(role: .screen, chunks: [
            MediaChunkDescriptor(relativePath: "a.mp4", sequence: 0, sessionStart: -0.1,
                                 sessionEnd: 4, mediaDuration: 4.1, state: .sealed),
            MediaChunkDescriptor(relativePath: "b.mp4", sequence: 1, sessionStart: 5,
                                 sessionEnd: 10.1, mediaDuration: 5.1, state: .sealed)
        ])]
        var coverage = SyncCheck.trackCoverageRows(manifest: manifest)
        XCTAssertEqual(coverage.first?.maximumGap ?? 0, 1, accuracy: 0.0001)
        XCTAssertEqual(coverage.first?.hasCoverageFailure, true)

        manifest.mediaTracks?[0].chunks[1].sessionStart = 4.05
        coverage = SyncCheck.trackCoverageRows(manifest: manifest)
        XCTAssertEqual(coverage.first?.hasCoverageFailure, false)
    }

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

    // MARK: - 20260812-145046.qreataproj (clean/simultaneous stop; live host-time anchor bug)

    /// Real numbers from the user's `20260812-145046.qreataproj` recording — a clean stop,
    /// no anomalies — used both here (verdict logic) and in `AnchorCorrectionTests` (the
    /// post-hoc correction math that fixes the camera/mic anchors this bug produced).
    private func cleanStopManifest() -> ProjectManifest {
        ProjectManifest(version: 1, createdAt: "2026-08-12T14:50:46Z",
                        screenFile: "screen.mp4", cameraFile: "camera.mp4", micFile: "mic.m4a",
                        cursorFile: "cursor.json",
                        durationSeconds: 25.703,
                        width: 1920, height: 1080, fps: 30,
                        screenStartHostTime: 42428.997,
                        cameraStartHostTime: 42429.512,
                        micStartHostTime: 42428.505,
                        sessionStartHostTime: 42430.685)
    }

    private func cleanStopFileDurations() -> [String: Double?] {
        ["screen.mp4": 27.665, "camera.mp4": 22.591, "mic.m4a": 27.433]
    }

    /// `ScreenTrackRecorderLive` anchors from the actual first-frame PTS already — this is
    /// the one track that should report OK, both before and after the camera/mic anchor fix.
    func testCleanStopScreenTrackIsOK() {
        let rows = SyncCheck.rows(manifest: cleanStopManifest(), fileDurations: cleanStopFileDurations())
        guard let screen = rows.first(where: { $0.name == "screen.mp4" }) else {
            return XCTFail("expected a screen.mp4 row")
        }
        XCTAssertFalse(screen.exceedsFileDuration)
        XCTAssertTrue(screen.verdictLine.hasSuffix("OK"), screen.verdictLine)
    }

    /// The confirmed root cause this whole fix wave targets: the camera's LIVE anchor was
    /// stamped ~4.29s before the file's actual first frame, so the mapped range runs past
    /// the file's real (probed) 22.591s duration — a manifest with this uncorrected anchor
    /// (an OLD recording, never rewritten) must keep reporting DESYNC.
    func testCleanStopCameraTrackIsDesync() {
        let rows = SyncCheck.rows(manifest: cleanStopManifest(), fileDurations: cleanStopFileDurations())
        guard let camera = rows.first(where: { $0.name == "camera.mp4" }) else {
            return XCTFail("expected a camera.mp4 row")
        }
        XCTAssertTrue(camera.exceedsFileDuration)
        XCTAssertTrue(camera.verdictLine.hasSuffix("DESYNC"), camera.verdictLine)
    }

    /// The audible desync: mic's live anchor was stamped ~0.45s early, same shape of bug as
    /// the camera's, just smaller.
    func testCleanStopMicTrackIsDesync() {
        let rows = SyncCheck.rows(manifest: cleanStopManifest(), fileDurations: cleanStopFileDurations())
        guard let mic = rows.first(where: { $0.name == "mic.m4a" }) else {
            return XCTFail("expected a mic.m4a row")
        }
        XCTAssertTrue(mic.exceedsFileDuration)
        XCTAssertTrue(mic.verdictLine.hasSuffix("DESYNC"), mic.verdictLine)
    }

    func testVerdictLineFormatsNameDurationLeadInAndMappedRange() {
        let rows = SyncCheck.rows(manifest: cleanStopManifest(), fileDurations: cleanStopFileDurations())
        guard let mic = rows.first(where: { $0.name == "mic.m4a" }) else {
            return XCTFail("expected a mic.m4a row")
        }
        XCTAssertTrue(mic.verdictLine.contains("mic.m4a:"), mic.verdictLine)
        XCTAssertTrue(mic.verdictLine.contains("fileDuration=27.433s"), mic.verdictLine)
        XCTAssertTrue(mic.verdictLine.contains("leadIn=+2.180s"), mic.verdictLine)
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
