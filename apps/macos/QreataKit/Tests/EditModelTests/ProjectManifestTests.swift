import XCTest
@testable import EditModel

final class ProjectManifestTests: XCTestCase {
    func testStandardManifest() {
        let m = ProjectManifest.standard(duration: 30, width: 1920, height: 1080, fps: 30,
                                         hasCamera: true, hasMic: false, hasCursor: true,
                                         now: "2026-08-09T10:00:00.000Z")
        XCTAssertEqual(m.screenFile, "screen.mp4")
        XCTAssertEqual(m.cameraFile, "camera.mp4")
        XCTAssertNil(m.micFile)
        XCTAssertEqual(m.cursorFile, "cursor.json")
        XCTAssertEqual(m.version, 1)
    }

    func testRoundTrip() throws {
        let m = ProjectManifest.standard(duration: 5, width: 1280, height: 720, fps: 30,
                                         hasCamera: false, hasMic: true, hasCursor: false,
                                         now: "t")
        let decoded = try JSONDecoder().decode(ProjectManifest.self,
                                               from: try JSONEncoder().encode(m))
        XCTAssertEqual(decoded, m)
        XCTAssertNil(decoded.cameraFile)
        XCTAssertEqual(decoded.micFile, "mic.m4a")
    }

    func testStandardManifestCarriesHostTimeAnchors() {
        let m = ProjectManifest.standard(duration: 30, width: 1920, height: 1080, fps: 30,
                                         hasCamera: true, hasMic: true, hasCursor: true,
                                         now: "t", screenStartHostTime: 1.5,
                                         cameraStartHostTime: 2.5, micStartHostTime: 1.75,
                                         sessionStartHostTime: 1.0)
        XCTAssertEqual(m.screenStartHostTime, 1.5)
        XCTAssertEqual(m.cameraStartHostTime, 2.5)
        XCTAssertEqual(m.micStartHostTime, 1.75)
        XCTAssertEqual(m.sessionStartHostTime, 1.0)
    }

    /// Manifests written before the sync-anchor fields existed must still decode: the new
    /// fields are additive and Optional, so missing keys should decode to `nil` rather than
    /// failing.
    func testDecodesLegacyManifestWithoutHostTimeFields() throws {
        let legacyJSON = """
        {
            "version": 1,
            "createdAt": "2026-08-09T10:00:00.000Z",
            "screenFile": "screen.mp4",
            "cameraFile": null,
            "micFile": null,
            "cursorFile": "cursor.json",
            "durationSeconds": 30,
            "width": 1920,
            "height": 1080,
            "fps": 30
        }
        """
        let decoded = try JSONDecoder().decode(ProjectManifest.self,
                                               from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.screenFile, "screen.mp4")
        XCTAssertNil(decoded.screenStartHostTime)
        XCTAssertNil(decoded.cameraStartHostTime)
        XCTAssertNil(decoded.micStartHostTime)
        XCTAssertNil(decoded.sessionStartHostTime)
        XCTAssertNil(decoded.screenContinuations)
        XCTAssertNil(decoded.mediaTracks)
    }

    /// `screenContinuations` (the fix for a mid-recording screen restart, see
    /// `ScreenTrackRecorderLive.handleStreamDeathMidRecording`) round-trips through
    /// encode/decode with its own host-time anchor intact.
    func testScreenContinuationsRoundTrip() throws {
        let continuation = ScreenContinuation(file: "screen-continued-1.mp4", startHostTime: 412.75)
        let m = ProjectManifest.standard(duration: 936, width: 1920, height: 1080, fps: 30,
                                         hasCamera: true, hasMic: true, hasCursor: true,
                                         now: "t", screenContinuations: [continuation])
        let decoded = try JSONDecoder().decode(ProjectManifest.self,
                                               from: try JSONEncoder().encode(m))
        XCTAssertEqual(decoded, m)
        XCTAssertEqual(decoded.screenContinuations, [continuation])
        XCTAssertEqual(decoded.screenContinuations?.first?.startHostTime, 412.75)
    }

    /// An empty continuations array collapses to `nil` — the common (no restart needed)
    /// case should serialize identically to a manifest built before this field existed.
    func testEmptyScreenContinuationsCollapsesToNil() {
        let m = ProjectManifest.standard(duration: 30, width: 1920, height: 1080, fps: 30,
                                         hasCamera: false, hasMic: false, hasCursor: true,
                                         now: "t", screenContinuations: [])
        XCTAssertNil(m.screenContinuations)
    }

    /// Manifests written by an OLDER build that doesn't know about `screenContinuations` at
    /// all (the field wasn't present in the JSON, not even as `null`) must still decode —
    /// same additive-field contract as the host-time anchors above.
    func testDecodesManifestWithoutScreenContinuationsField() throws {
        let json = """
        {
            "version": 1,
            "createdAt": "2026-08-13T07:34:56.000Z",
            "screenFile": "screen.mp4",
            "cameraFile": "camera.mp4",
            "micFile": "mic.m4a",
            "cursorFile": "cursor.json",
            "durationSeconds": 936.6,
            "width": 1920,
            "height": 1080,
            "fps": 30
        }
        """
        let decoded = try JSONDecoder().decode(ProjectManifest.self, from: Data(json.utf8))
        XCTAssertNil(decoded.screenContinuations)
        XCTAssertEqual(decoded.durationSeconds, 936.6)
    }
}
