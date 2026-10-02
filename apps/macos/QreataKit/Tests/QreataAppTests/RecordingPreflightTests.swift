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

    func testCameraOnlyDoesNotRequireScreenPermissionOrCaptureTarget() {
        let config = RecordingConfiguration(mode: .cameraOnly, cameraCanvasFormat: .portrait,
                                            captureCamera: true, captureMic: true)
        let report = evaluate(configuration: config) { kind in
            kind == .screen ? .denied : .granted
        }

        XCTAssertTrue(report.canRecord)
        XCTAssertEqual(report.items.map(\.check), [.cameraPermission, .microphonePermission, .diskSpace])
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

    func testWarningDiskSpaceAlsoBlocksRecording() {
        // Default policy: 1 MB/s screen estimate, 256 MiB reserve, warning below 120s.
        let freeBytes = Int64(256 * 1024 * 1024 + 60 * 1_000_000)
        let report = evaluate(configuration: configuration(), freeBytes: freeBytes) { _ in .granted }

        XCTAssertFalse(report.canRecord)
        XCTAssertEqual(report.items.first(where: { $0.check == .diskSpace })?.status, .blocked)
    }

    func testDiskGateIncludesCameraAndAudioAtTheSelectedQuality() {
        let config = RecordingConfiguration(preset: .p1080, captureCamera: true, captureMic: true,
                                            captureTarget: .display(.init(displayID: 7)))
        // This passed the old screen-only estimate, then failed at session startup.
        let report = evaluate(configuration: config, freeBytes: 464_019_456) { _ in .granted }
        XCTAssertFalse(report.canRecord)
        let disk = report.items.first { $0.check == .diskSpace }
        XCTAssertEqual(disk?.status, .blocked)
        XCTAssertEqual(disk?.disk?.expectedBytesPerSecond ?? 0, 2_282_000, accuracy: 1)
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

final class ActiveRecordingPreflightTests: XCTestCase {
    func testItemIdentityIsItsTrack() {
        let item = ActivePreflightItem(track: .camera, status: .ready,
                                       sampleCount: 1, diagnosticDetail: nil)
        XCTAssertEqual(item.id, .camera)
    }

    func testStartupFailureDoesNotInventFailuresForEveryDevice() {
        let report = ActivePreflightEvaluator.evaluate(
            expectedTracks: [.screen, .systemAudio, .camera, .microphone], snapshot: nil,
            startFailure: .startup)
        XCTAssertFalse(report.canRecord)
        XCTAssertTrue(report.items.isEmpty)
        XCTAssertEqual(report.startupFailure, .startup)
    }

    func testDiskFailurePreservesEstimateWithoutReportingBrokenStreams() {
        let estimate = CaptureDiskEstimate(status: .warning, freeBytes: 464_019_456)
        let failure = ActivePreflightFailure(error: RecordingError.diskSpace(estimate))
        let report = ActivePreflightEvaluator.evaluate(
            expectedTracks: [.screen, .systemAudio, .camera, .microphone], snapshot: nil,
            startFailure: failure)
        XCTAssertFalse(report.canRecord)
        XCTAssertTrue(report.items.isEmpty)
        XCTAssertEqual(report.startupFailure, .diskSpace(estimate))
    }

    func testMissingSnapshotUsesTheSameRequiredVersusOptionalGate() {
        let report = ActivePreflightEvaluator.evaluate(
            expectedTracks: [.screen, .systemAudio], snapshot: nil)

        XCTAssertFalse(report.canRecord)
        XCTAssertEqual(report.items.first { $0.track == .screen }?.status, .blocked)
        XCTAssertEqual(report.items.first { $0.track == .systemAudio }?.status, .warning)
    }

    func testAllExpectedTracksWithSamplesAreReady() {
        let snapshot = CaptureHealthSnapshot(
            timestamp: 1,
            status: .healthy,
            tracks: [
                TrackHealthSnapshot(track: .screen, sampleCount: 10),
                TrackHealthSnapshot(track: .systemAudio, sampleCount: 2),
                TrackHealthSnapshot(track: .camera, sampleCount: 5),
                TrackHealthSnapshot(track: .microphone, sampleCount: 8)
            ])

        let report = ActivePreflightEvaluator.evaluate(
            expectedTracks: [.screen, .systemAudio, .camera, .microphone],
            snapshot: snapshot)

        XCTAssertTrue(report.canRecord)
        XCTAssertTrue(report.items.allSatisfy { $0.status == .ready })
    }

    func testMissingRequiredVideoOrMicrophoneBlocksRecording() {
        let snapshot = CaptureHealthSnapshot(
            timestamp: 1,
            status: .starting,
            tracks: [
                TrackHealthSnapshot(track: .screen, sampleCount: 1),
                TrackHealthSnapshot(track: .systemAudio, sampleCount: 0),
                TrackHealthSnapshot(track: .camera, sampleCount: 0),
                TrackHealthSnapshot(track: .microphone, sampleCount: 0)
            ])

        let report = ActivePreflightEvaluator.evaluate(
            expectedTracks: [.screen, .systemAudio, .camera, .microphone],
            snapshot: snapshot)

        XCTAssertFalse(report.canRecord)
        XCTAssertEqual(report.items.first { $0.track == .camera }?.status, .blocked)
        XCTAssertEqual(report.items.first { $0.track == .microphone }?.status, .blocked)
    }

    func testSilentSystemAudioWarnsButDoesNotBlock() {
        let snapshot = CaptureHealthSnapshot(
            timestamp: 1,
            status: .healthy,
            tracks: [
                TrackHealthSnapshot(track: .screen, sampleCount: 3),
                TrackHealthSnapshot(track: .systemAudio, sampleCount: 0)
            ])

        let report = ActivePreflightEvaluator.evaluate(
            expectedTracks: [.screen, .systemAudio], snapshot: snapshot)

        XCTAssertTrue(report.canRecord)
        XCTAssertEqual(report.items.first { $0.track == .systemAudio }?.status, .warning)
    }

    func testStaticScreenTransportHeartbeatIsReadyWithoutPixelChange() {
        let snapshot = CaptureHealthSnapshot(
            timestamp: 1,
            status: .healthy,
            tracks: [TrackHealthSnapshot(track: .screen, status: .healthy,
                                         lastSampleAt: 1, sampleCount: 0)])

        let report = ActivePreflightEvaluator.evaluate(expectedTracks: [.screen], snapshot: snapshot)

        XCTAssertTrue(report.canRecord)
        XCTAssertEqual(report.items.first?.status, .ready)
    }

    func testDisconnectedTrackBlocksEvenAfterEarlierSamples() {
        let snapshot = CaptureHealthSnapshot(
            timestamp: 1,
            status: .disconnected,
            tracks: [TrackHealthSnapshot(track: .screen, status: .disconnected,
                                         connected: false, sampleCount: 4)])

        let report = ActivePreflightEvaluator.evaluate(expectedTracks: [.screen], snapshot: snapshot)

        XCTAssertFalse(report.canRecord)
        XCTAssertEqual(report.items.first?.status, .blocked)
    }

    func testScreenWatchdogRequiresSustainedPostStartStall() {
        var watchdog = ScreenStallWatchdog(requiredConsecutiveStaleTicks: 2)
        let neverStarted = CaptureHealthSnapshot(timestamp: 1, status: .stale,
            tracks: [TrackHealthSnapshot(track: .screen, status: .stale, sampleCount: 0)])
        XCTAssertFalse(watchdog.observe(neverStarted))

        let stalled = CaptureHealthSnapshot(timestamp: 2, status: .stale,
            tracks: [TrackHealthSnapshot(track: .screen, status: .stale, sampleCount: 10)])
        XCTAssertFalse(watchdog.observe(stalled))
        XCTAssertTrue(watchdog.observe(stalled))
        XCTAssertFalse(watchdog.observe(stalled))
    }

    func testHealthyHeartbeatResetsScreenWatchdog() {
        var watchdog = ScreenStallWatchdog(requiredConsecutiveStaleTicks: 2)
        let stalled = CaptureHealthSnapshot(timestamp: 1, status: .stale,
            tracks: [TrackHealthSnapshot(track: .screen, status: .stale, sampleCount: 2)])
        let healthy = CaptureHealthSnapshot(timestamp: 2, status: .healthy,
            tracks: [TrackHealthSnapshot(track: .screen, status: .healthy, sampleCount: 2)])
        XCTAssertFalse(watchdog.observe(stalled))
        XCTAssertFalse(watchdog.observe(healthy))
        XCTAssertFalse(watchdog.observe(stalled))
    }

    func testWatchdogClampsInvalidThresholdToOne() {
        var watchdog = ScreenStallWatchdog(requiredConsecutiveStaleTicks: 0)
        let stalled = CaptureHealthSnapshot(timestamp: 1, status: .stale,
            tracks: [TrackHealthSnapshot(track: .screen, status: .stale, sampleCount: 1)])

        XCTAssertEqual(watchdog.requiredConsecutiveStaleTicks, 1)
        XCTAssertTrue(watchdog.observe(stalled))
    }
}
