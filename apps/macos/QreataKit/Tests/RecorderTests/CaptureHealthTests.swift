import XCTest
@testable import Recorder

final class CaptureHealthTests: XCTestCase {
    func testHeartbeatKeepsSourceLiveWithoutInflatingWriterCounters() {
        var now = 0.0
        let monitor = CaptureHealthMonitor(tracks: [CaptureTrack.camera],
                                           policy: .init(staleAfter: 2, startupGrace: 10),
                                           now: { now })
        monitor.start()
        now = 9
        monitor.recordHeartbeat(.camera)
        now = 10.5

        let snapshot = monitor.tick()
        XCTAssertEqual(snapshot.tracks.first?.status, .healthy)
        XCTAssertEqual(snapshot.tracks.first?.sampleCount, 0)
        XCTAssertTrue(snapshot.issues.isEmpty)
    }

    private func policy(_ overrides: (inout CaptureHealthPolicy) -> Void = { _ in }) -> CaptureHealthPolicy {
        var value = CaptureHealthPolicy(diskReserveBytes: 0, screenBitrate: 8_000_000,
                                        cameraBitrate: 4_000_000, microphoneBitrate: 128_000,
                                        systemAudioBitrate: 128_000)
        overrides(&value)
        return value
    }

    func testHalfSecondTickerDoesNotDeclareFreshTrackStaleBeforeTwoSeconds() {
        let monitor = CaptureHealthMonitor(tracks: [.screen], policy: policy(), now: { 100 })
        XCTAssertEqual(monitor.tick(at: 100).tracks[0].status, .starting)
        monitor.recordSample(.screen, at: 100)
        XCTAssertEqual(monitor.tick(at: 100.5).tracks[0].status, .healthy)
        XCTAssertEqual(monitor.tick(at: 101.9).tracks[0].status, .healthy)
        XCTAssertEqual(monitor.tick(at: 102).tracks[0].status, .stale)
        XCTAssertEqual(monitor.tick(at: 102).issueTransitions.filter { $0.kind == .started }.count, 0)
    }

    func testStartupGracePreventsNoFirstSampleFalsePositive() {
        var p = policy()
        p.staleAfter = 2
        p.startupGrace = 10
        let monitor = CaptureHealthMonitor(tracks: [.camera], policy: p, now: { 0 })

        XCTAssertEqual(monitor.tick(at: 2.5).tracks[0].status, .starting)
        XCTAssertTrue(monitor.tick(at: 2.5).issues.isEmpty)
        XCTAssertEqual(monitor.tick(at: 10).tracks[0].status, .stale)
    }

    func testStaleIssueIsEmittedOnceAndResolvedOnce() {
        let monitor = CaptureHealthMonitor(tracks: [.screen], policy: policy(), now: { 0 })
        monitor.recordSample(.screen, at: 0)
        XCTAssertEqual(monitor.tick(at: 0).issueTransitions.count, 0)
        let stale = monitor.tick(at: 2)
        XCTAssertEqual(stale.issueTransitions.map(\.kind), [.started])
        XCTAssertEqual(stale.issueTransitions[0].issue.id, "track.screen.stale")
        XCTAssertEqual(monitor.tick(at: 2.5).issueTransitions.count, 0)
        monitor.recordSample(.screen, at: 2.5)
        let recovered = monitor.tick(at: 2.5)
        XCTAssertEqual(recovered.issueTransitions.map(\.kind), [.resolved])
        XCTAssertEqual(recovered.issueTransitions[0].issue.id, "track.screen.stale")
    }

    func testDropRatesUseDeliveredPlusDroppedAndThresholds() {
        let monitor = CaptureHealthMonitor(tracks: [.screen], policy: policy(), now: { 0 })
        monitor.recordSample(.screen, count: 99, at: 0)
        monitor.recordDroppedSamples(.screen, count: 1, at: 0)
        XCTAssertEqual(monitor.tick(at: 0).tracks[0].status, .degraded)
        monitor.recordDroppedSamples(.screen, count: 5, at: 0)
        XCTAssertEqual(monitor.tick(at: 0).tracks[0].status, .critical)
        XCTAssertEqual(monitor.tick(at: 0).tracks[0].droppedSampleRate, 6.0 / 105.0, accuracy: 0.000_001)
    }

    func testDropRateIsRollingFiveSecondsAndCountersExposeBytes() {
        let monitor = CaptureHealthMonitor(tracks: [.screen], policy: policy(), now: { 0 })
        monitor.recordSample(.screen, count: 99, bytesWritten: 4096, at: 0)
        monitor.recordDroppedSamples(.screen, count: 10, at: 0)
        XCTAssertEqual(monitor.tick(at: 0).tracks[0].status, .critical)
        monitor.recordSample(.screen, at: 5.001)
        let healed = monitor.tick(at: 5.001)
        XCTAssertEqual(healed.tracks[0].droppedSampleRate, 0)
        XCTAssertEqual(healed.tracks[0].status, .healthy)
        XCTAssertEqual(healed.tracks[0].bytesWritten, 4096)
        monitor.recordBytesWritten(1024, for: .screen)
        XCTAssertEqual(monitor.tick(at: 5.1).tracks[0].bytesWritten, 5120)
    }

    func testStoppedStateIgnoresLateObservations() {
        let monitor = CaptureHealthMonitor(tracks: [.screen], policy: policy(), now: { 0 })
        monitor.recordSample(.screen, at: 0)
        monitor.stop(at: 1)
        XCTAssertEqual(monitor.tick(at: 1).status, .stopped)
        monitor.recordSample(.screen, bytesWritten: 99, at: 2)
        let stopped = monitor.tick(at: 20)
        XCTAssertEqual(stopped.tracks[0].status, .stopped)
        XCTAssertEqual(stopped.tracks[0].bytesWritten, 0)
        XCTAssertTrue(stopped.issues.isEmpty)
    }

    func testDisconnectedFailedAndRecoveryTransitions() {
        let monitor = CaptureHealthMonitor(tracks: [.microphone], policy: policy(), now: { 10 })
        monitor.recordSample(.microphone, at: 10)
        monitor.setConnected(false, for: .microphone, at: 11)
        XCTAssertEqual(monitor.tick(at: 11).tracks[0].status, .disconnected)
        monitor.setConnected(true, for: .microphone, at: 11.5)
        XCTAssertEqual(monitor.tick(at: 11.5).tracks[0].status, .recovering)
        // Reconnection itself is not a sample. Once the one-tick recovery grace ends,
        // the unchanged last sample correctly becomes stale.
        XCTAssertEqual(monitor.tick(at: 12).tracks[0].status, .stale)
        monitor.recordSample(.microphone, at: 12)
        XCTAssertEqual(monitor.tick(at: 12).tracks[0].status, .healthy)
        monitor.fail(.microphone, message: "device stopped")
        XCTAssertEqual(monitor.tick(at: 12).tracks[0].status, .failed)
        monitor.recover(.microphone, at: 12.5)
        XCTAssertEqual(monitor.tick(at: 12.5).tracks[0].status, .recovering)
    }

    func testAudioLevelsAreClampedAndVideoLevelsCanBeNil() {
        let monitor = CaptureHealthMonitor(tracks: [.microphone, .screen], policy: policy(), now: { 0 })
        monitor.setAudioLevel(2, for: .microphone)
        monitor.setAudioLevel(-1, for: .screen)
        let snapshot = monitor.tick(at: 0)
        XCTAssertEqual(snapshot.tracks.first(where: { $0.track == .microphone })?.audioLevel, 1)
        XCTAssertNil(snapshot.tracks.first(where: { $0.track == .screen })?.audioLevel)
    }

    func testDiskEstimateUsesOnlyEnabledTrackBitratesAndThresholds() {
        var p = policy()
        p.diskWarningSeconds = 300
        p.diskCriticalSeconds = 30
        let monitor = CaptureHealthMonitor(tracks: [.screen, .microphone], policy: p, now: { 0 })
        // 8,128,000 bits/s = 1,016,000 bytes/s. 150 seconds is above the
        // critical min(2 GiB, 120 seconds bitrate), but below the 300-second warning.
        monitor.updateFreeBytes(150 * 1_016_000)
        let warning = monitor.tick(at: 0)
        XCTAssertEqual(warning.disk.status, .warning)
        XCTAssertEqual(warning.disk.estimatedBytesPerSecond, 1_016_000)
        XCTAssertEqual(warning.status, .degraded)
        monitor.updateFreeBytes(20 * 1_016_000)
        let critical = monitor.tick(at: 0)
        XCTAssertEqual(critical.disk.status, .critical)
        XCTAssertEqual(critical.status, .critical)
    }

    func testNoBitrateConfiguredKeepsDiskEstimateHealthy() {
        let p = CaptureHealthPolicy(screenBitrate: 0)
        let monitor = CaptureHealthMonitor(tracks: [.screen], policy: p, now: { 0 })
        monitor.updateFreeBytes(1)
        let snapshot = monitor.tick(at: 0)
        XCTAssertEqual(snapshot.disk.status, .healthy)
        XCTAssertNil(snapshot.disk.estimatedSecondsRemaining)
    }

    func testLiveRuntimeSerializesMediaCallbacksAndDeduplicatesWarningTransition() {
        var now: TimeInterval = 0
        var p = policy()
        p.staleAfter = 2
        let runtime = LiveCaptureHealth(tracks: [.screen, .systemAudio], policy: p, now: { now })

        runtime.observe(.sample(.screen, bytes: 120))
        runtime.observe(.sample(.systemAudio, bytes: 20))
        now = 0.6
        let healthy = runtime.tick(freeBytes: nil, at: now)
        XCTAssertEqual(healthy.status, .healthy)
        XCTAssertEqual(healthy.tracks.first(where: { $0.track == .screen })?.bytesWritten, 120)

        runtime.observe(.failed(.screen, message: "stream stopped"))
        let firstFailure = runtime.tick(freeBytes: nil, at: now)
        XCTAssertEqual(firstFailure.issueTransitions.filter { $0.kind == .started }.map(\.issue.id),
                       ["track.screen.failed"])
        let repeatedFailure = runtime.tick(freeBytes: nil, at: now + 0.5)
        XCTAssertTrue(repeatedFailure.issueTransitions.isEmpty)
    }

    func testDiskPreflightBlocksCriticalVolumeBeforeWriters() {
        var p = policy()
        p.diskReserveBytes = 0
        p.diskCriticalFreeBytesCap = 100
        p.diskCriticalMinimumSeconds = 100
        p.screenBitrate = 8
        let destination = URL(fileURLWithPath: "/tmp/future.qreataproj")

        XCTAssertThrowsError(try CaptureDiskSafety.preflight(destination: destination, tracks: [.screen], policy: p,
                                                              availableBytes: { _ in 50 })) { error in
            guard case let RecordingError.diskSpace(estimate) = error else {
                return XCTFail("expected disk-space error, got \(error)")
            }
            XCTAssertEqual(estimate.status, .critical)
        }
        XCTAssertNoThrow(try CaptureDiskSafety.preflight(destination: destination, tracks: [.screen], policy: p,
                                                          availableBytes: { _ in 1_000 }))
    }

    func testDiskPreflightBlocksWarningBecauseRecordingDurationIsUnknown() {
        var p = policy()
        p.diskReserveBytes = 0
        p.diskWarningSeconds = 300
        p.diskCriticalSeconds = 30
        p.diskCriticalFreeBytesCap = 100
        p.diskCriticalMinimumSeconds = 100
        p.screenBitrate = 8
        let destination = URL(fileURLWithPath: "/tmp/future.qreataproj")

        XCTAssertThrowsError(try CaptureDiskSafety.preflight(
            destination: destination, tracks: [.screen], policy: p,
            availableBytes: { _ in 150 }
        ))
    }

    func testAudioPeakMeterClampsPCMValues() {
        XCTAssertEqual(CaptureHealthAudioLevel.peak(bytes: [0, 0, 255, 127], bitsPerSample: 16, isFloat: false), 1)
        XCTAssertEqual(CaptureHealthAudioLevel.peak(bytes: [0, 0, 0, 63], bitsPerSample: 32, isFloat: true), 0.5)
    }
}
