import XCTest
import EditModel
@testable import Transcription

final class MicTimebaseTests: XCTestCase {
    func makeManifest(sessionStart: Double?, micStart: Double?) -> ProjectManifest {
        ProjectManifest.standard(duration: 10, width: 1920, height: 1080, fps: 30,
                                 hasCamera: false, hasMic: true, hasCursor: false,
                                 now: "2026-08-10T10:00:00.000Z",
                                 micStartHostTime: micStart,
                                 sessionStartHostTime: sessionStart)
    }

    func testLeadInIsZeroWhenAnchorsMissing() {
        XCTAssertEqual(MicTimebase.micLeadIn(manifest: makeManifest(sessionStart: nil, micStart: nil)), 0)
        XCTAssertEqual(MicTimebase.micLeadIn(manifest: makeManifest(sessionStart: 100, micStart: nil)), 0)
        XCTAssertEqual(MicTimebase.micLeadIn(manifest: makeManifest(sessionStart: nil, micStart: 100)), 0)
    }

    func testLeadInIsSessionStartMinusMicStart() {
        // Mic started 2s after session start -> mic file t=0 is session t=2 -> leadIn = -2.
        let manifest = makeManifest(sessionStart: 100, micStart: 102)
        XCTAssertEqual(MicTimebase.micLeadIn(manifest: manifest), -2)
    }

    func testLeadInCanBePositiveWhenMicStartedBeforeSession() {
        let manifest = makeManifest(sessionStart: 100, micStart: 97)
        XCTAssertEqual(MicTimebase.micLeadIn(manifest: manifest), 3)
    }

    func testSessionTimeIsFileTimeMinusLeadIn() {
        XCTAssertEqual(MicTimebase.sessionTime(fileTime: 5, micLeadIn: -2), 7)
        XCTAssertEqual(MicTimebase.sessionTime(fileTime: 5, micLeadIn: 3), 2)
        XCTAssertEqual(MicTimebase.sessionTime(fileTime: 5, micLeadIn: 0), 5)
    }

    func testRoundTripMatchesRenderPlanFormula() {
        // fileTime = sessionTime + leadIn, so sessionTime(fileTime(t)) == t.
        let manifest = makeManifest(sessionStart: 1000, micStart: 1003.5)
        let leadIn = MicTimebase.micLeadIn(manifest: manifest)
        let sessionTime: Double = 12.25
        let fileTime = sessionTime + leadIn
        XCTAssertEqual(MicTimebase.sessionTime(fileTime: fileTime, micLeadIn: leadIn), sessionTime, accuracy: 1e-9)
    }
}
