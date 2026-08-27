import XCTest
@testable import Recorder

final class CaptureDeviceSelectionPolicyTests: XCTestCase {
    func testExplicitMissingSelectionNeverFallsBackToDefaultDevice() {
        let resolved = CaptureDeviceSelectionPolicy.resolve(requestedID: "disconnected-device",
                                                            lookup: { _ in nil as String? },
                                                            defaultDevice: { "default" })
        XCTAssertNil(resolved)
    }

    func testAbsentSelectionUsesDefaultDevice() {
        let resolved = CaptureDeviceSelectionPolicy.resolve(requestedID: nil,
                                                            lookup: { _ in "selected" },
                                                            defaultDevice: { "default" })
        XCTAssertEqual(resolved, "default")
    }

    func testExplicitSelectionUsesExactRequestedDevice() {
        let resolved = CaptureDeviceSelectionPolicy.resolve(requestedID: "mic-2",
                                                            lookup: { $0 == "mic-2" ? "mic-2" : nil },
                                                            defaultDevice: { "default" })
        XCTAssertEqual(resolved, "mic-2")
    }
}
