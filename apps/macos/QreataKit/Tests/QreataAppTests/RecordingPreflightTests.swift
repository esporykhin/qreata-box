import XCTest
@testable import QreataApp
import Recorder

final class RecordingPreflightTests: XCTestCase {
    private let destination = URL(fileURLWithPath: "/tmp/qreata-preflight-tests")
    private let catalog = CaptureSourceCatalog(
        displays: [CaptureDisplaySource(displayID: 7, widthInPoints: 1_920,
                                        heightInPoints: 1_080, backingScaleFactor: 2,
                                        displayName: "Test display")],
        windows: [],
        applications: []
    )

    func testScreenOnlyRecordingDoesNotRequireCameraOrMicrophonePermission() {
        let report = evaluate(configuration: configuration()) { kind in
            kind == .screen ? .granted : .denied
        }

        XCTAssertTrue(report.canRecord)
        XCTAssertEqual(report.items.map(\.check), [.screenPermission, .captureSource, .diskSpace])
    }

    func testEnabledMicrophoneRequiresPermission() {
        let report = evaluate(configuration: configuration(captureMic: true)) { kind in
            kind == .microphone ? .denied : .granted
        }

        XCTAssertFalse(report.canRecord)
        XCTAssertEqual(report.items.first(where: { $0.check == .microphonePermission })?.status, .blocked)
    }

    func testMissingExactSourceBlocksInsteadOfFallingBack() {
        let missing = RecordingConfiguration(captureTarget: .display(.init(displayID: 404)))
        let report = evaluate(configuration: missing) { _ in .granted }

        XCTAssertFalse(report.canRecord)
        let source = report.items.first { $0.check == .captureSource }
        XCTAssertEqual(source?.status, .blocked)
        XCTAssertEqual(source?.sourceError, .targetNotFound(.display))
    }

    func testCriticalDiskSpaceBlocksRecording() {
        let report = evaluate(configuration: configuration(), freeBytes: 1) { _ in .granted }

        XCTAssertFalse(report.canRecord)
        XCTAssertEqual(report.items.first(where: { $0.check == .diskSpace })?.status, .blocked)
    }

    func testUnknownDiskCapacityWarnsButDoesNotBlock() {
        let report = evaluate(configuration: configuration(), freeBytes: nil) { _ in .granted }

        XCTAssertTrue(report.canRecord)
        XCTAssertEqual(report.items.first(where: { $0.check == .diskSpace })?.status, .warning)
    }

    private func configuration(captureMic: Bool = false) -> RecordingConfiguration {
        RecordingConfiguration(captureMic: captureMic,
                               captureTarget: .display(.init(displayID: 7)))
    }

    private func evaluate(configuration: RecordingConfiguration,
                          freeBytes: Int64? = 100 * 1024 * 1024 * 1024,
                          permissions: (PermissionKind) -> PermissionState) -> RecordingPreflightReport {
        RecordingPreflightEvaluator.evaluate(
            configuration: configuration,
            destination: destination,
            catalog: catalog,
            permissionState: permissions,
            ownApplicationBundleIdentifier: "ru.qreata.studio",
            includeFocusReminder: false,
            availableBytes: { _ in freeBytes }
        )
    }

    func testFocusReminderWarnsWithoutBlockingRecording() {
        let report = RecordingPreflightEvaluator.evaluate(
            configuration: configuration(), destination: destination, catalog: catalog,
            permissionState: { _ in .granted }, ownApplicationBundleIdentifier: "ru.qreata.studio",
            includeFocusReminder: true, availableBytes: { _ in 100 * 1024 * 1024 * 1024 }
        )

        XCTAssertTrue(report.canRecord)
        XCTAssertEqual(report.items.first(where: { $0.check == .focusMode })?.status, .warning)
    }
}
