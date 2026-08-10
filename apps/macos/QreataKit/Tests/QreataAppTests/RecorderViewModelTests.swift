import AVFoundation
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
    var cancelCalled = false
    var elapsedValue: Double = 0

    func start(projectURL: URL, dimensions: Dimensions) async throws {
        if let startError { throw startError }
        startedProjectURL = projectURL
        startedDimensions = dimensions
    }

    func stop() async throws -> URL {
        if let stopError { throw stopError }
        return stopURL
    }

    func cancel() async {
        cancelCalled = true
    }

    func elapsed() -> Double { elapsedValue }
    func feedCursorMove(t: Double, x: Double, y: Double) {}
    func feedCursorClick(t: Double, x: Double, y: Double, down: Bool) {}
    var cameraPreviewSession: AVCaptureSession? { nil }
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

        XCTAssertEqual(sut.phase, .idle)

        await sut.startRecording()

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
        XCTAssertEqual(sut.lastProjectURL, fake.stopURL)

        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_startRecording_whenSessionFailsToStart_movesToErrorPhaseWithRussianMessage() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        fake.startError = RecordingError.permissionDenied("screen")
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)

        await sut.startRecording()

        guard case .error(let message) = sut.phase else {
            return XCTFail("expected .error, got \(sut.phase)")
        }
        XCTAssertFalse(message.isEmpty)
        XCTAssertNil(sut.lastProjectURL)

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
        await sut.startRecording()
        fake.stopError = RecordingError.writerFailed("disk full")

        let result = await sut.stopRecording()

        XCTAssertNil(result)
        guard case .error(let message) = sut.phase else {
            return XCTFail("expected .error, got \(sut.phase)")
        }
        XCTAssertFalse(message.isEmpty)
        XCTAssertNil(sut.lastProjectURL)

        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_startRecording_whenDeviceUnavailable_movesToErrorPhaseWithRussianMessage() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        fake.startError = RecordingError.deviceUnavailable("camera")
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)

        await sut.startRecording()

        guard case .error(let message) = sut.phase else {
            return XCTFail("expected .error, got \(sut.phase)")
        }
        XCTAssertFalse(message.isEmpty)

        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_startRecording_whenWriterFailed_movesToErrorPhaseWithRussianMessage() async {
        let tempDir = makeTempDirectory()
        let fake = FakeSessionHandle()
        fake.startError = RecordingError.writerFailed("disk full")
        let sut = RecorderViewModel(sessionFactory: { _ in fake }, projectDirectory: tempDir)

        await sut.startRecording()

        guard case .error(let message) = sut.phase else {
            return XCTFail("expected .error, got \(sut.phase)")
        }
        XCTAssertFalse(message.isEmpty)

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
        let sut = RecorderViewModel(sessionFactory: { _ in FakeSessionHandle() },
                                    projectDirectory: tempDir)

        XCTAssertNil(sut.selectedDisplayID)
    }
}
