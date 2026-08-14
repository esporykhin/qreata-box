import XCTest
@testable import EditModel

final class ScreenLeadInRecoveryTests: XCTestCase {
    func testRecoversRealRestartedProjectWhosePrimaryAnchorWasOverwritten() {
        let manifest = ProjectManifest.standard(
            duration: 540.738481291668, width: 1728, height: 1080, fps: 30,
            hasCamera: true, hasMic: true, hasCursor: true, now: "test",
            screenStartHostTime: 12755.07615229167,
            sessionStartHostTime: 12504.45722725,
            screenContinuations: [ScreenContinuation(file: "screen-continued-1.mp4",
                                                       startHostTime: 12755.04788341667)])

        XCTAssertEqual(ScreenLeadInRecovery.leadIn(manifest: manifest, primaryDuration: 251.62),
                       1.02934383333, accuracy: 0.001)
    }

    func testKeepsValidPrimaryAnchor() {
        let manifest = ProjectManifest.standard(
            duration: 10, width: 100, height: 100, fps: 30,
            hasCamera: false, hasMic: false, hasCursor: false, now: "test",
            screenStartHostTime: 98, sessionStartHostTime: 100,
            screenContinuations: [ScreenContinuation(file: "screen-continued-1.mp4", startHostTime: 105)])
        XCTAssertEqual(ScreenLeadInRecovery.leadIn(manifest: manifest, primaryDuration: 7), 2)
    }
}
