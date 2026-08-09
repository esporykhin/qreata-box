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
}
