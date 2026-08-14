import XCTest
@testable import EditModel

final class MicLeadInRecoveryTests: XCTestCase {
    func testRecoversPausedRecordingFromRealProject() {
        let manifest = ProjectManifest.standard(
            duration: 275.8822580416654, width: 1728, height: 1080, fps: 30,
            hasCamera: true, hasMic: true, hasCursor: true, now: "test",
            screenStartHostTime: 10063.84949458334,
            cameraStartHostTime: 10064.19503241667,
            micStartHostTime: 10212.33759908334,
            sessionStartHostTime: 10065.47821075)

        XCTAssertEqual(MicLeadInRecovery.leadIn(manifest: manifest), 0)
        XCTAssertEqual(MicLeadInRecovery.leadIn(manifest: manifest, fileDuration: 278.1213333333333),
                       2.2390752916679, accuracy: 0.001)
    }

    func testKeepsValidStoredLeadIn() {
        let manifest = ProjectManifest.standard(
            duration: 10, width: 100, height: 100, fps: 30,
            hasCamera: false, hasMic: true, hasCursor: false, now: "test",
            micStartHostTime: 98, sessionStartHostTime: 100)
        XCTAssertEqual(MicLeadInRecovery.leadIn(manifest: manifest, fileDuration: 12.5), 2)
    }
}
