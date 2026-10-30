import AVFoundation
import EditModel
import XCTest
import Recorder
@testable import QreataApp

@MainActor
private final class FakeSessionHandle: SessionHandle {
    var startedProjectURL: URL?
    var startedDimensions: Dimensions?
    var startError: Error?
    var stopURL = URL(fileURLWithPath: "/tmp/does-not-matter.qreataproj")
    var stopError: Error?
    var stopCallCount = 0
    var cancelCalled = false
    var elapsedValue: Double = 0
    /// Called at the very start of `stop()`/`cancel()`, before either does anything else —
    /// lets tests observe ordering relative to `cameraPreviewPresenter` calls.
    var onStopBegin: (() -> Void)?
    var onCancelBegin: (() -> Void)?

    func start(projectURL: URL, dimensions: Dimensions) async throws {
        if let startError { throw startError }
        startedProjectURL = projectURL
        startedDimensions = dimensions
    }

    func stop() async throws -> URL {
        stopCallCount += 1
        onStopBegin?()
        if let stopError { throw stopError }
        return stopURL
    }

    func cancel() async {
        onCancelBegin?()
        cancelCalled = true
    }

    func elapsed() -> Double { elapsedValue }
    func feedCursorMove(t: Double, x: Double, y: Double) {}
    func feedCursorClick(t: Double, x: Double, y: Double, down: Bool) {}
    var cameraPreviewSession: AVCaptureSession?

    var isPaused = false
    var pauseCallCount = 0
    var resumeCallCount = 0

    func pause() async {
        pauseCallCount += 1
        isPaused = true
    }

    func resume() async {
        resumeCallCount += 1
        isPaused = false
    }

    private var healthHandler: ((CaptureHealthSnapshot) -> Void)?

    func setHealthSnapshotHandler(_ handler: @escaping (CaptureHealthSnapshot) -> Void) {
        healthHandler = handler
    }

    func emitHealth(_ snapshot: CaptureHealthSnapshot) {
        healthHandler?(snapshot)
    }
}

@MainActor
final class RecorderViewModelTests: XCTestCase {
    private func makeTempDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("RecorderViewModelTests-\(UUID().uuidString)")
    }

    func test_startThenStop_happyPath_transitionsPhasesAndReturnsURLUnderInjectedDirectory() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
        let sut = RecorderViewModel(sessionFactory: { _ in fake },
                                    projectDirectory: tempDir,
                                    now: { fixedDate })

        var completed = 0
        sut.onRecordingCompleted = { completed += 1 }
        XCTAssertEqual(sut.phase, .idle)

        await sut.startRecording()
        XCTAssertEqual(completed, 0)

        guard case .recording(let started) = sut.phase else {
            return XCTFail("expected .recording, got \(sut.phase)")
        }
        XCTAssertEqual(started, fixedDate)
        XCTAssertEqual(fake.startedProjectURL?.deletingLastPathComponent().path, tempDir.path)
        XCTAssertEqual(fake.startedProjectURL?.pathExtension, "qreataproj")
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempDir.path))

        let resultURL = await sut.stopRecording()

        XCTAssertEqual(sut.phase, .idle)
        XCTAssertEqual(resultURL, fake.stopURL)
        XCTAssertEqual(completed, 1)
        XCTAssertEqual(sut.lastProjectURL, fake.stopURL)

        try? FileManager.default.removeItem(at: tempDir)
    }

    func testLowDiskHealthTickStopsOnceAndOpensPreservedRecording() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)
        var openedURL: URL?
        sut.openEditorAfterStop = { openedURL = $0 }
        await sut.startRecording()

        let lowDisk = CaptureHealthSnapshot(
            timestamp: 1,
            status: .degraded,
            tracks: [TrackHealthSnapshot(track: .screen)],
            disk: CaptureDiskEstimate(status: .warning, freeBytes: 300_000_000,
                                      estimatedBytesPerSecond: 2_000_000,
                                      estimatedSecondsRemaining: 20)
        )
        fake.emitHealth(lowDisk)
        fake.emitHealth(lowDisk)
        for _ in 0..<10 where fake.stopCallCount == 0 { await Task.yield() }

        XCTAssertEqual(fake.stopCallCount, 1)
        XCTAssertEqual(openedURL, fake.stopURL)
        XCTAssertEqual(sut.phase, .idle)
        XCTAssertEqual(sut.lastRecordingWarning,
                       QreataL10n.tr("recording.lowDiskAutoStopped"))
    }

    func test_addClip_stopAppendsFinalizedTakeAndReturnsOriginalProject() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        let target = tempDir.appendingPathComponent("original.qreataproj")
        var received: (URL, URL)?
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir,
                                    appendProject: { source, destination in
            received = (source, destination)
            return destination
        })
        sut.prepareToAppendClip(to: target)

        await sut.startRecording()
        let result = await sut.stopRecording()

        XCTAssertEqual(received?.0, fake.stopURL)
        XCTAssertEqual(received?.1, target)
        XCTAssertEqual(result, target)
        XCTAssertEqual(sut.lastProjectURL, target)
        XCTAssertNil(sut.appendTargetProjectURL)
    }

    func testActivePreflightApprovalIsReusedForMatchingConfigurationAndInvalidatedOnStartFailure() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)
        let now = Date(timeIntervalSince1970: 1_000)
        sut.rememberActivePreflightApproval(now: now)
        XCTAssertTrue(sut.hasFreshActivePreflightApproval(now: now.addingTimeInterval(10)))

        fake.startError = RecordingError.writerFailed("failed")
        await sut.startRecording()

        XCTAssertFalse(sut.hasFreshActivePreflightApproval(now: now.addingTimeInterval(11)))
    }

    func test_addClip_mergeFailurePreservesAndOpensStandaloneTake() async {
        struct MergeError: Error {}
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir,
                                    appendProject: { _, _ in throw MergeError() })
        sut.prepareToAppendClip(to: tempDir.appendingPathComponent("original.qreataproj"))

        await sut.startRecording()
        let result = await sut.stopRecording()

        XCTAssertEqual(result, fake.stopURL)
        XCTAssertEqual(sut.lastProjectURL, fake.stopURL)
        XCTAssertEqual(sut.phase, .idle)
        XCTAssertNotNil(sut.lastRecordingWarning)
        XCTAssertNil(sut.appendTargetProjectURL)
    }

    func test_cancelAppendPreparationClearsTargetWithoutStartingCapture() {
        let tempDir = makeTempDirectory()
        let sut = RecorderViewModel(sessionFactory: { _ in FakeSessionHandle() }, projectDirectory: tempDir)
        sut.prepareToAppendClip(to: tempDir.appendingPathComponent("original.qreataproj"))

        sut.cancelAppendPreparation()

        XCTAssertNil(sut.appendTargetProjectURL)
        XCTAssertEqual(sut.phase, .idle)
    }

    func test_replaceTake_stopUsesPreparedRangeReturnsTargetAndClearsPreparation() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        let target = tempDir.appendingPathComponent("original.qreataproj")
        let range = TimeRange(start: 2, end: 3)
        var received: (URL, URL, TimeRange)?
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir,
                                    replaceProject: { source, destination, sourceRange in
            received = (source, destination, sourceRange)
            return destination
        })
        sut.prepareToReplaceTake(in: target, sourceRange: range)

        await sut.startRecording()
        let result = await sut.stopRecording()

        XCTAssertEqual(received?.0, fake.stopURL)
        XCTAssertEqual(received?.1, target)
        XCTAssertEqual(received?.2, range)
        XCTAssertEqual(result, target)
        XCTAssertEqual(sut.lastProjectURL, target)
        XCTAssertNil(sut.replaceTakePreparation)
        XCTAssertNil(sut.appendTargetProjectURL)
    }

    func test_replaceTake_failurePreservesStandaloneAndClearsPreparation() async {
        struct ReplaceError: Error {}
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir,
                                    replaceProject: { _, _, _ in throw ReplaceError() })
        sut.prepareToReplaceTake(in: tempDir.appendingPathComponent("original.qreataproj"),
                                 sourceRange: TimeRange(start: 2, end: 3))

        await sut.startRecording()
        let result = await sut.stopRecording()

        XCTAssertEqual(result, fake.stopURL)
        XCTAssertEqual(sut.lastProjectURL, fake.stopURL)
        XCTAssertEqual(sut.phase, .idle)
        XCTAssertNotNil(sut.lastRecordingWarning)
        XCTAssertNil(sut.replaceTakePreparation)
    }

    func test_cancelRecordingClearsReplaceTakePreparation() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)
        sut.prepareToReplaceTake(in: tempDir.appendingPathComponent("original.qreataproj"),
                                 sourceRange: TimeRange(start: 2, end: 3))

        await sut.startRecording()
        await sut.cancelRecording()

        XCTAssertTrue(fake.cancelCalled)
        XCTAssertNil(sut.replaceTakePreparation)
        XCTAssertEqual(sut.phase, .idle)
    }

    func test_restartDuringReplaceTakeCancelsTemporaryTakeAndRearmsSamePreparation() async {
        let tempDir = makeTempDirectory()
        let target = tempDir.appendingPathComponent("original.qreataproj")
        let range = TimeRange(start: 2, end: 3)
        var fakes: [FakeSessionHandle] = []
        var received: (URL, URL, TimeRange)?
        let sut = RecorderViewModel(sessionFactory: { _ in
            let fake = FakeSessionHandle()
            fakes.append(fake)
            return fake
        }, projectDirectory: tempDir, replaceProject: { source, destination, sourceRange in
            received = (source, destination, sourceRange)
            return destination
        })
        let preparation = RecorderViewModel.ReplaceTakePreparation(projectURL: target, sourceRange: range)
        sut.prepareToReplaceTake(in: target, sourceRange: range)

        await sut.startRecording()
        await sut.restartRecording()

        XCTAssertEqual(fakes.count, 2)
        XCTAssertTrue(fakes[0].cancelCalled)
        XCTAssertEqual(sut.replaceTakePreparation, preparation)
        guard case .recording = sut.phase else { return XCTFail("replacement was not re-armed") }

        let result = await sut.stopRecording()
        XCTAssertEqual(received?.0, fakes[1].stopURL)
        XCTAssertEqual(received?.1, target)
        XCTAssertEqual(received?.2, range)
        XCTAssertEqual(result, target)
    }

    func test_replaceTakeAutoStopStopsAndOpensEditor() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        fake.elapsedValue = 0.5
        let target = tempDir.appendingPathComponent("original.qreataproj")
        var opened: URL?
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir,
                                    replaceProject: { _, destination, _ in destination },
                                    replacementSleep: { _ in })
        sut.openEditorAfterStop = { opened = $0 }
        sut.prepareToReplaceTake(in: target, sourceRange: TimeRange(start: 2, end: 2.5))

        await sut.startRecording()
        for _ in 0..<4 { await Task.yield() }

        XCTAssertEqual(opened, target)
        XCTAssertEqual(sut.lastProjectURL, target)
        XCTAssertNil(sut.replaceTakePreparation)
        XCTAssertEqual(sut.phase, .idle)
    }

    func test_startRecording_whenScreenPermissionDenied_movesToErrorPhaseWithPermissionKindAndSettingsMessage() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        fake.startError = RecordingError.permissionDenied("screen")
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)

        await sut.startRecording()

        guard case .error(let message) = sut.phase else {
            return XCTFail("expected .error, got \(sut.phase)")
        }
        XCTAssertEqual(message,
            "Нет разрешения на запись экрана. Включите Qreata в Настройках → Конфиденциальность → Запись экрана и перезапустите приложение.")
        XCTAssertEqual(sut.lastErrorKind, .permission)
        XCTAssertNil(sut.lastProjectURL)

        try? FileManager.default.removeItem(at: tempDir)
    }

    /// Camera/mic permission denials still land in `.error`, but must NOT classify as
    /// `.permission` — that kind exists specifically to gate the "Открыть настройки →
    /// Запись экрана" shortcut, which would be the wrong settings pane for these.
    func test_startRecording_whenCameraPermissionDenied_movesToErrorPhaseWithOtherKind() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        fake.startError = RecordingError.permissionDenied("camera")
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)

        await sut.startRecording()

        guard case .error(let message) = sut.phase else {
            return XCTFail("expected .error, got \(sut.phase)")
        }
        XCTAssertFalse(message.isEmpty)
        XCTAssertEqual(sut.lastErrorKind, .other)

        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_stopRecording_whenScreenPermissionDenied_movesToErrorPhaseWithPermissionKind() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)
        await sut.startRecording()
        fake.stopError = RecordingError.permissionDenied("screen")

        let result = await sut.stopRecording()

        XCTAssertNil(result)
        guard case .error = sut.phase else {
            return XCTFail("expected .error, got \(sut.phase)")
        }
        XCTAssertEqual(sut.lastErrorKind, .permission)

        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_startRecording_whenSessionFactoryThrows_movesToErrorPhase() async {
        let tempDir = makeTempDirectory()
        struct FactoryError: Error {}
        let sut = RecorderViewModel(sessionFactory: { _ in throw FactoryError() },
                                    projectDirectory: tempDir)

        await sut.startRecording()

        guard case .error = sut.phase else {
            return XCTFail("expected .error, got \(sut.phase)")
        }

        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_cancelRecording_returnsToIdleWithoutSettingLastProjectURL() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)
        await sut.startRecording()

        await sut.cancelRecording()

        XCTAssertEqual(sut.phase, .idle)
        XCTAssertNil(sut.lastProjectURL)
        XCTAssertTrue(fake.cancelCalled)

        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_cancelRecording_whenNothingRecording_staysIdle() async {
        let tempDir = makeTempDirectory()
        let sut = RecorderViewModel(sessionFactory: { _ in FakeSessionHandle() },
                                    projectDirectory: tempDir)

        await sut.cancelRecording()

        XCTAssertEqual(sut.phase, .idle)
    }

    func test_restartRecording_whileRecording_finalizesThenStartsFreshSessionWithSameSettings() async {
        let tempDir = makeTempDirectory()
        var createdFakes: [FakeSessionHandle] = []
        let sut = RecorderViewModel(sessionFactory: { _ in
            let fake = FakeSessionHandle()
            createdFakes.append(fake)
            return fake
        }, projectDirectory: tempDir)
        sut.preset = .p4k

        await sut.startRecording()
        XCTAssertEqual(createdFakes.count, 1)

        await sut.restartRecording()

        guard case .recording = sut.phase else {
            return XCTFail("expected .recording after restart, got \(sut.phase)")
        }
        XCTAssertEqual(createdFakes.count, 2)
        XCTAssertFalse(createdFakes[0].cancelCalled)
        XCTAssertEqual(sut.lastProjectURL, createdFakes[0].stopURL)
        XCTAssertEqual(sut.preset, .p4k)
        XCTAssertNotEqual(createdFakes[0].startedProjectURL, createdFakes[1].startedProjectURL,
                          "rapid restart must never reuse a project package")

        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_restartRecording_whenNothingRecording_startsFreshSession() async {
        let tempDir = makeTempDirectory()
        let sut = RecorderViewModel(sessionFactory: { _ in FakeSessionHandle() },
                                    projectDirectory: tempDir)

        await sut.restartRecording()

        guard case .recording = sut.phase else {
            return XCTFail("expected .recording, got \(sut.phase)")
        }

        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_stopRecording_whenNothingRecording_returnsNil() async {
        let tempDir = makeTempDirectory()
        let sut = RecorderViewModel(sessionFactory: { _ in FakeSessionHandle() },
                                    projectDirectory: tempDir)

        let result = await sut.stopRecording()

        XCTAssertNil(result)
        XCTAssertEqual(sut.phase, .idle)
    }

    func test_stopRecording_whenSessionStopFails_movesToErrorPhaseAndReturnsNil() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)
        var completed = 0
        sut.onRecordingCompleted = { completed += 1 }
        await sut.startRecording()
        fake.stopError = RecordingError.writerFailed("disk full")

        let result = await sut.stopRecording()

        XCTAssertNil(result)
        XCTAssertEqual(completed, 0)
        guard case .error(let message) = sut.phase else {
            return XCTFail("expected .error, got \(sut.phase)")
        }
        XCTAssertEqual(message, "Ошибка записи: disk full.")
        XCTAssertNil(sut.lastProjectURL)

        try? FileManager.default.removeItem(at: tempDir)
    }

    /// `deviceUnavailable`'s Russian message must include the underlying payload — the
    /// generic "Устройство записи недоступно" (with no detail) was the exact symptom of
    /// the original bug report (a misclassified permission error looked identical to an
    /// unrelated device failure); the message now always carries whatever detail the
    /// recorder attached.
    func test_startRecording_whenDeviceUnavailable_movesToErrorPhaseWithPayloadInMessage() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        fake.startError = RecordingError.deviceUnavailable("камера: устройство не найдено")
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)

        await sut.startRecording()

        guard case .error(let message) = sut.phase else {
            return XCTFail("expected .error, got \(sut.phase)")
        }
        XCTAssertEqual(message, "Устройство недоступно: камера: устройство не найдено.")
        XCTAssertEqual(sut.lastErrorKind, .other)

        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_startRecording_whenWriterFailed_movesToErrorPhaseWithPayloadInMessage() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        fake.startError = RecordingError.writerFailed("disk full")
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)

        await sut.startRecording()

        guard case .error(let message) = sut.phase else {
            return XCTFail("expected .error, got \(sut.phase)")
        }
        XCTAssertEqual(message, "Ошибка записи: disk full.")

        try? FileManager.default.removeItem(at: tempDir)
    }

    /// Reentrancy guard: `startRecording()` only proceeds from `.idle`/`.error`. A second
    /// call while already `.recording` (e.g. a double-tap, or a second `Task {
    /// await viewModel.startRecording() }` firing before the first one's `await` chain
    /// resolves) must not race a second `sessionFactory`/`handle.start(...)` against the
    /// first — asserted here via the factory call count, which the guard's early `return`
    /// prevents from incrementing a second time.
    func test_startRecording_whenAlreadyRecording_isANoOp() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        var factoryCallCount = 0
        let sut = RecorderViewModel(sessionFactory: { _ in
            factoryCallCount += 1
            return fake
        }, projectDirectory: tempDir)

        await sut.startRecording()
        XCTAssertEqual(factoryCallCount, 1)
        guard case .recording = sut.phase else {
            return XCTFail("expected .recording after the first start, got \(sut.phase)")
        }

        await sut.startRecording()

        XCTAssertEqual(factoryCallCount, 1,
            "a second startRecording() while already .recording must be a no-op")
        guard case .recording = sut.phase else {
            return XCTFail("expected to remain .recording, got \(sut.phase)")
        }

        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_defaultProjectDirectory_isMoviesQreataUnderHomeDirectory() {
        let expected = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Movies")
            .appendingPathComponent("Qreata")

        XCTAssertEqual(RecorderViewModel.defaultProjectDirectory, expected)
    }

    func test_selectedDisplayID_defaultsToNil_meaningMainDisplay() {
        let tempDir = makeTempDirectory()
        let suite = "qreata-default-display-test-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: tempDir)
        }
        let sut = RecorderViewModel(sessionFactory: { _ in FakeSessionHandle() },
                                    projectDirectory: tempDir, settings: AppSettings(defaults: defaults))
        XCTAssertNil(sut.selectedDisplayID)
    }

    /// Root-cause fix: showing the camera preview bubble via a `.recording`-phase-change
    /// trigger (fired here, in `startRecording()`, right after `handle.start(...)`
    /// returned) meant the preview layer attached to the camera's live `AVCaptureSession`
    /// *while it was already recording* — reconfiguring the capture graph and silently
    /// finalizing `camera.mp4` at ~0.3s every time. Presenting now happens from inside
    /// `SessionHandleLive`'s own `start()` (via `CameraTrackRecorderLive.previewAttachment`,
    /// invoked before movie recording begins), wired through the SAME `cameraPreviewPresenter`
    /// closure `QreataApp` hands to `SessionHandleLive`'s initializer — so the view model
    /// itself must never call it on a successful start, or the bubble would show (and the
    /// session graph would reconfigure) a second time, right after real recording is
    /// already underway.
    func test_startRecording_whenCameraEnabled_doesNotCallCameraPreviewPresenterItself() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        fake.cameraPreviewSession = AVCaptureSession()
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)
        sut.cameraEnabled = true
        var presentedCount = 0
        sut.cameraPreviewPresenter = { _ in presentedCount += 1 }

        await sut.startRecording()

        XCTAssertEqual(presentedCount, 0,
            "the view model must not present the preview itself — that's SessionHandleLive's job now")

        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_cameraBackground_defaultsToNil() {
        let tempDir = makeTempDirectory()
        let sut = RecorderViewModel(sessionFactory: { _ in FakeSessionHandle() },
                                    projectDirectory: tempDir)

        XCTAssertNil(sut.cameraBackground)
    }

    func test_cameraPreview_defaultsToDisabled() {
        let tempDir = makeTempDirectory()
        let sut = RecorderViewModel(sessionFactory: { _ in FakeSessionHandle() },
                                    projectDirectory: tempDir)

        XCTAssertFalse(sut.cameraPreviewEnabled)
    }

    func test_startRecording_disablesIdleCameraPreview() async {
        let tempDir = makeTempDirectory()
        let sut = RecorderViewModel(sessionFactory: { _ in FakeSessionHandle() },
                                    projectDirectory: tempDir)
        sut.cameraPreviewEnabled = true

        await sut.startRecording()

        XCTAssertFalse(sut.cameraPreviewEnabled)
        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_stopRecording_disablesIdleCameraPreview() async {
        let tempDir = makeTempDirectory()
        let sut = RecorderViewModel(sessionFactory: { _ in FakeSessionHandle() },
                                    projectDirectory: tempDir)
        await sut.startRecording()
        sut.cameraPreviewEnabled = true

        _ = await sut.stopRecording()

        XCTAssertFalse(sut.cameraPreviewEnabled)
        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_cancelRecording_disablesIdleCameraPreview() async {
        let tempDir = makeTempDirectory()
        let sut = RecorderViewModel(sessionFactory: { _ in FakeSessionHandle() },
                                    projectDirectory: tempDir)
        await sut.startRecording()
        sut.cameraPreviewEnabled = true

        await sut.cancelRecording()

        XCTAssertFalse(sut.cameraPreviewEnabled)
        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_cursorEnabled_defaultsToTrue() {
        let tempDir = makeTempDirectory()
        let sut = RecorderViewModel(sessionFactory: { _ in FakeSessionHandle() },
                                    projectDirectory: tempDir)

        XCTAssertTrue(sut.cursorEnabled)
    }

    func test_startRecording_passesCursorEnabledThroughToSessionFactoryConfiguration() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        var capturedConfiguration: RecordingConfiguration?
        let sut = RecorderViewModel(sessionFactory: { configuration in
            capturedConfiguration = configuration
            return fake
        }, projectDirectory: tempDir)
        sut.cursorEnabled = false

        await sut.startRecording()

        XCTAssertEqual(capturedConfiguration?.cursorEnabled, false)

        try? FileManager.default.removeItem(at: tempDir)
    }

    /// Root-cause fix for a live repro: `SelfPreviewController.stop()` (torn down by
    /// `LauncherView` via `preRecordingHandoff`) is asynchronous — the camera device
    /// isn't actually released until its `sessionQueue` work finishes. If `startRecording`
    /// called `sessionFactory` without awaiting the handoff first, `CameraTrackRecorderLive
    /// .configureSession()` could try to open the SAME device while the self-preview
    /// session still held it, surfacing as `deviceUnavailable` right when the user clicks
    /// "Записать". Asserted here via an ordering log, not just "was called" — a handoff
    /// that fires but isn't awaited to completion before the factory runs would pass a
    /// weaker assertion while still reproducing the bug.
    func test_startRecording_awaitsPreRecordingHandoffBeforeCallingSessionFactory() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        var events: [String] = []
        let sut = RecorderViewModel(sessionFactory: { _ in
            events.append("factory")
            return fake
        }, projectDirectory: tempDir)
        sut.preRecordingHandoff = {
            events.append("handoff:begin")
            // A real await boundary (not just a synchronous closure call) — if
            // `startRecording` didn't actually `await` this, `"factory"` could land
            // before `"handoff:end"` ever gets appended.
            try? await Task.sleep(nanoseconds: 1_000_000)
            events.append("handoff:end")
        }

        await sut.startRecording()

        XCTAssertEqual(events, ["handoff:begin", "handoff:end", "factory"])

        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_startRecording_failureRollsBackWarmCameraHandoffBeforeShowingError() async {
        enum FactoryError: Error { case failed }

        let tempDir = makeTempDirectory()
        var events: [String] = []
        let sut = RecorderViewModel(sessionFactory: { _ in
            events.append("factory")
            throw FactoryError.failed
        }, projectDirectory: tempDir)
        sut.preRecordingHandoff = {
            events.append("handoff")
        }
        sut.preRecordingRollback = {
            events.append("rollback:begin")
            try? await Task.sleep(nanoseconds: 1_000_000)
            events.append("rollback:end")
        }

        await sut.startRecording()

        XCTAssertEqual(events, ["handoff", "factory", "rollback:begin", "rollback:end"])
        guard case .error = sut.phase else {
            return XCTFail("expected an error after the failed factory")
        }
        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_startRecording_handleStartFailureAlsoRollsBackWarmCameraHandoff() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        fake.startError = RecordingError.deviceUnavailable("camera")
        var events: [String] = []
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)
        sut.preRecordingHandoff = { events.append("handoff") }
        sut.preRecordingRollback = { events.append("rollback") }

        await sut.startRecording()

        XCTAssertEqual(events, ["handoff", "rollback"])
        guard case .error = sut.phase else {
            return XCTFail("expected an error after the failed handle start")
        }
        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_startRecording_withNoPreRecordingHandoff_stillCallsSessionFactory() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)

        await sut.startRecording()

        guard case .recording = sut.phase else {
            return XCTFail("expected .recording, got \(sut.phase)")
        }

        try? FileManager.default.removeItem(at: tempDir)
    }

    /// The chosen effect rides along in `RecordingConfiguration.cameraBackground` — this
    /// is the only channel `SessionHandleLive` (built fresh per-recording by
    /// `sessionFactory`) has to learn about it, since it doesn't otherwise see the view
    /// model. Only meaningful with a camera track: no effect should leak into the
    /// configuration when the camera itself isn't being recorded.
    func test_startRecording_passesCameraBackgroundThroughToSessionFactoryConfiguration() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        var capturedConfiguration: RecordingConfiguration?
        let sut = RecorderViewModel(sessionFactory: { configuration in
            capturedConfiguration = configuration
            return fake
        }, projectDirectory: tempDir)
        sut.cameraEnabled = true
        sut.cameraBackground = .blur(intensity: 0.7)

        await sut.startRecording()

        XCTAssertEqual(capturedConfiguration?.cameraBackground, .blur(intensity: 0.7))

        try? FileManager.default.removeItem(at: tempDir)
    }

    /// Guards the "can't pick a different color" repro: `cameraBackground` is only read
    /// correctly by downstream consumers (`SelfPreviewController.setEffect`,
    /// `CameraPreviewWindowController`) if setting `.color(hex:)` a second time with a
    /// DIFFERENT hex actually sticks — a caching/equality bug that compared effects by case
    /// only (ignoring the associated hex) would silently keep the first color forever. This
    /// asserts the view model's own published value, the one every observer reads from.
    func test_cameraBackground_settingColorTwiceWithDifferentHex_endsWithSecondHex() {
        let tempDir = makeTempDirectory()
        let sut = RecorderViewModel(sessionFactory: { _ in FakeSessionHandle() },
                                    projectDirectory: tempDir)

        sut.cameraBackground = .color(hex: "#191919")
        sut.cameraBackground = .color(hex: "#F43F5E")

        XCTAssertEqual(sut.cameraBackground, .color(hex: "#F43F5E"))

        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_startRecording_whenCameraDisabled_doesNotPassCameraBackgroundThroughEvenIfSet() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        var capturedConfiguration: RecordingConfiguration?
        let sut = RecorderViewModel(sessionFactory: { configuration in
            capturedConfiguration = configuration
            return fake
        }, projectDirectory: tempDir)
        sut.cameraEnabled = false
        sut.cameraBackground = .color(hex: "#F43F5E")

        await sut.startRecording()

        XCTAssertNil(capturedConfiguration?.cameraBackground)

        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_startRecording_whenCameraDisabled_doesNotCallCameraPreviewPresenter() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        fake.cameraPreviewSession = AVCaptureSession()
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)
        sut.cameraEnabled = false
        var presentedCount = 0
        sut.cameraPreviewPresenter = { _ in presentedCount += 1 }

        await sut.startRecording()

        XCTAssertEqual(presentedCount, 0)

        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_stopRecording_callsCameraPreviewPresenterWithNil() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        fake.cameraPreviewSession = AVCaptureSession()
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)
        sut.cameraEnabled = true
        var presented: [AVCaptureSession?] = []
        sut.cameraPreviewPresenter = { session in presented.append(session) }
        await sut.startRecording()

        _ = await sut.stopRecording()

        // Only the hide-on-stop call — `startRecording()` no longer presents the bubble
        // itself (that moved to `SessionHandleLive`, see `cameraPreviewPresenter`'s doc
        // comment), so this fake (which doesn't simulate that) only ever sees the `nil`.
        XCTAssertEqual(presented.count, 1)
        guard let lastCall = presented.last else {
            return XCTFail("expected a presenter call")
        }
        XCTAssertNil(lastCall)

        try? FileManager.default.removeItem(at: tempDir)
    }

    /// Guards against a stop-hang hypothesis: the camera preview layer shares the camera's
    /// `AVCaptureSession`, so hiding the preview (which detaches the layer from that
    /// session) must run BEFORE `session.stop()` is awaited, not after — otherwise the
    /// preview layer could still be attached while the camera track tries to stop.
    func test_stopRecording_callsCameraPreviewPresenterWithNilBeforeAwaitingSessionStop() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        fake.cameraPreviewSession = AVCaptureSession()
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)
        sut.cameraEnabled = true
        var events: [String] = []
        sut.cameraPreviewPresenter = { session in
            if session == nil { events.append("presenter:nil") }
        }
        fake.onStopBegin = { events.append("session:stop") }
        await sut.startRecording()
        events.removeAll()

        _ = await sut.stopRecording()

        XCTAssertEqual(events, ["presenter:nil", "session:stop"])

        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_cancelRecording_callsCameraPreviewPresenterWithNil() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        fake.cameraPreviewSession = AVCaptureSession()
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)
        sut.cameraEnabled = true
        var presented: [AVCaptureSession?] = []
        sut.cameraPreviewPresenter = { session in presented.append(session) }
        await sut.startRecording()

        await sut.cancelRecording()

        // Only the hide-on-cancel call — see the matching comment in
        // `test_stopRecording_callsCameraPreviewPresenterWithNil`.
        XCTAssertEqual(presented.count, 1)
        guard let lastCall = presented.last else {
            return XCTFail("expected a presenter call")
        }
        XCTAssertNil(lastCall)

        try? FileManager.default.removeItem(at: tempDir)
    }

    /// Same ordering guard as `stopRecording`'s, for `cancelRecording`.
    func test_cancelRecording_callsCameraPreviewPresenterWithNilBeforeAwaitingSessionCancel() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        fake.cameraPreviewSession = AVCaptureSession()
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)
        sut.cameraEnabled = true
        var events: [String] = []
        sut.cameraPreviewPresenter = { session in
            if session == nil { events.append("presenter:nil") }
        }
        fake.onCancelBegin = { events.append("session:cancel") }
        await sut.startRecording()
        events.removeAll()

        await sut.cancelRecording()

        XCTAssertEqual(events, ["presenter:nil", "session:cancel"])

        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_pauseRecording_whileRecording_callsThroughAndTogglesIsPaused() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)
        await sut.startRecording()
        XCTAssertFalse(sut.isPaused)

        await sut.pauseRecording()

        XCTAssertEqual(fake.pauseCallCount, 1)
        XCTAssertTrue(sut.isPaused)

        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_resumeRecording_whilePaused_callsThroughAndTogglesIsPaused() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)
        await sut.startRecording()
        await sut.pauseRecording()

        await sut.resumeRecording()

        XCTAssertEqual(fake.resumeCallCount, 1)
        XCTAssertFalse(sut.isPaused)

        try? FileManager.default.removeItem(at: tempDir)
    }

    /// Outside `.recording` (including `.preparing`, where there's no session yet), pause
    /// must be a no-op — asserted via the fake's call count, not just `isPaused` staying
    /// `false` (which could also happen if the guard fired the call but the fake ignored it).
    func test_pauseRecording_whenNotRecording_isANoOp() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)

        await sut.pauseRecording()

        XCTAssertEqual(fake.pauseCallCount, 0)
        XCTAssertFalse(sut.isPaused)
    }

    func test_resumeRecording_whenNotRecording_isANoOp() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)

        await sut.resumeRecording()

        XCTAssertEqual(fake.resumeCallCount, 0)
        XCTAssertFalse(sut.isPaused)
    }

    func test_stopRecording_resetsIsPausedToFalse() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)
        await sut.startRecording()
        await sut.pauseRecording()

        _ = await sut.stopRecording()

        XCTAssertFalse(sut.isPaused)

        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_currentElapsed_passesThroughToSessionElapsed() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        fake.elapsedValue = 42.5
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)

        XCTAssertEqual(sut.currentElapsed(), 0, "no session yet")

        await sut.startRecording()

        XCTAssertEqual(sut.currentElapsed(), 42.5)

        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_startRecording_callsRecordingHUDPresenterWithTrue() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)
        var presented: [Bool] = []
        sut.recordingHUDPresenter = { presented.append($0) }

        await sut.startRecording()

        XCTAssertEqual(presented, [true])

        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_stopRecording_callsRecordingHUDPresenterWithFalse() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)
        var presented: [Bool] = []
        sut.recordingHUDPresenter = { presented.append($0) }
        await sut.startRecording()

        _ = await sut.stopRecording()

        XCTAssertEqual(presented, [true, false])

        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_cancelRecording_callsRecordingHUDPresenterWithFalse() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)
        var presented: [Bool] = []
        sut.recordingHUDPresenter = { presented.append($0) }
        await sut.startRecording()

        await sut.cancelRecording()

        XCTAssertEqual(presented, [true, false])

        try? FileManager.default.removeItem(at: tempDir)
    }
}
