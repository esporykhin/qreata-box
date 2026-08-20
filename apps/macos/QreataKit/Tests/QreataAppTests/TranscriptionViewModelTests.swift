import XCTest
import EditModel
import Recorder
import Transcription
@testable import QreataApp

@MainActor
private final class FakeTranscriptionEngine: TranscriptionEngine {
    var result: Result<Transcript, Error> = .success(Transcript(locale: "ru-RU", segments: [], createdAt: "2026-08-10T10:00:00.000Z"))
    var progressValues: [Double] = [0.5, 1.0]
    private(set) var capturedURL: URL?
    private(set) var capturedLocale: String?

    nonisolated func transcribe(audioURL: URL, locale: String,
                                progress: @escaping (Double) -> Void) async throws -> Transcript {
        await MainActor.run {
            self.capturedURL = audioURL
            self.capturedLocale = locale
        }
        for value in await progressValues {
            progress(value)
            await Task.yield()
        }
        switch await result {
        case .success(let transcript): return transcript
        case .failure(let error): throw error
        }
    }
}

private struct DummyError: LocalizedError {
    var errorDescription: String? { "модель недоступна" }
}

@MainActor
final class TranscriptionViewModelTests: XCTestCase {
    var dir: URL!
    let store = ProjectStore()

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qreata-transcription-test-\(UUID().uuidString)/Rec.qreataproj")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir.deletingLastPathComponent())
    }

    func makeManifest(hasMic: Bool = true) -> ProjectManifest {
        ProjectManifest.standard(duration: 10, width: 1920, height: 1080, fps: 30,
                                 hasCamera: false, hasMic: hasMic, hasCursor: false,
                                 now: "2026-08-10T10:00:00.000Z")
    }

    func testNoMicTrackReportsHasMicTrackFalse() throws {
        let manifest = makeManifest(hasMic: false)
        try store.create(at: dir, manifest: manifest)
        let vm = TranscriptionViewModel(projectURL: dir, manifest: manifest, store: store,
                                        engine: FakeTranscriptionEngine())
        XCTAssertFalse(vm.hasMicTrack)
        vm.start()
        XCTAssertEqual(vm.phase, .idle)
    }

    func testStartRunsEngineAndReportsProgressThenDone() async throws {
        let manifest = makeManifest()
        try store.create(at: dir, manifest: manifest)
        let engine = FakeTranscriptionEngine()
        let transcript = Transcript(locale: "ru-RU",
                                    segments: [TranscriptSegment(start: 0, end: 1, text: "привет")],
                                    createdAt: "2026-08-10T10:00:00.000Z")
        engine.result = .success(transcript)

        let vm = TranscriptionViewModel(projectURL: dir, manifest: manifest, store: store, engine: engine)
        vm.start()
        XCTAssertEqual(vm.phase, .running(progress: 0))

        await vm.waitForRunningTask()

        XCTAssertEqual(vm.phase, .done(transcript))
        XCTAssertEqual(engine.capturedLocale, "ru-RU")
        XCTAssertEqual(engine.capturedURL, store.mediaURL(in: dir, file: "mic.m4a"))
    }

    func testStartSavesTranscriptToProjectStore() async throws {
        let manifest = makeManifest()
        try store.create(at: dir, manifest: manifest)
        let engine = FakeTranscriptionEngine()
        let transcript = Transcript(locale: "ru-RU", segments: [TranscriptSegment(start: 0, end: 1, text: "hi")],
                                    createdAt: "2026-08-10T10:00:00.000Z")
        engine.result = .success(transcript)

        let vm = TranscriptionViewModel(projectURL: dir, manifest: manifest, store: store, engine: engine)
        vm.start()
        await vm.waitForRunningTask()

        XCTAssertEqual(try store.loadTranscript(from: dir), transcript)
    }

    func testStartLoadsExistingTranscriptWithoutRunningEngine() async throws {
        let manifest = makeManifest()
        try store.create(at: dir, manifest: manifest)
        let saved = Transcript(locale: "ru-RU", segments: [TranscriptSegment(start: 0, end: 2, text: "уже есть")],
                               createdAt: "2026-08-10T09:00:00.000Z")
        try store.saveTranscript(saved, to: dir)

        let engine = FakeTranscriptionEngine()
        let vm = TranscriptionViewModel(projectURL: dir, manifest: manifest, store: store, engine: engine)
        vm.start()

        XCTAssertEqual(vm.phase, .done(saved))
        XCTAssertNil(engine.capturedURL)
    }

    func testStartFailurePropagatesAsFailedPhase() async throws {
        let manifest = makeManifest()
        try store.create(at: dir, manifest: manifest)
        let engine = FakeTranscriptionEngine()
        engine.result = .failure(DummyError())

        let vm = TranscriptionViewModel(projectURL: dir, manifest: manifest, store: store, engine: engine)
        vm.start()
        await vm.waitForRunningTask()

        guard case .failed(let message) = vm.phase else {
            return XCTFail("expected .failed, got \(vm.phase)")
        }
        XCTAssertTrue(message.contains("модель недоступна"))
    }

    func testStartIsNoOpWhenAlreadyRunning() async throws {
        let manifest = makeManifest()
        try store.create(at: dir, manifest: manifest)
        let engine = FakeTranscriptionEngine()
        engine.progressValues = [] // never resolves progress; still returns immediately after loop

        let vm = TranscriptionViewModel(projectURL: dir, manifest: manifest, store: store, engine: engine)
        vm.start()
        vm.start() // second call while running(progress: 0) should be a no-op
        await vm.waitForRunningTask()

        XCTAssertNotEqual(vm.phase, .idle)
    }

    func testRestartWithFreshTranscriptDeletesSavedFileAndReRuns() async throws {
        let manifest = makeManifest()
        try store.create(at: dir, manifest: manifest)
        let oldTranscript = Transcript(locale: "ru-RU",
                                       segments: [TranscriptSegment(start: 0, end: 1, text: "старое")],
                                       createdAt: "2026-08-10T09:00:00.000Z")
        try store.saveTranscript(oldTranscript, to: dir)

        let engine = FakeTranscriptionEngine()
        let freshTranscript = Transcript(locale: "ru-RU",
                                         segments: [TranscriptSegment(
                                             start: 0, end: 1, text: "новое",
                                             words: [TranscriptWord(start: 0, end: 1, text: "новое")]
                                         )],
                                         createdAt: "2026-08-10T10:00:00.000Z")
        engine.result = .success(freshTranscript)

        let vm = TranscriptionViewModel(projectURL: dir, manifest: manifest, store: store, engine: engine)
        vm.start()
        XCTAssertEqual(vm.phase, .done(oldTranscript))
        XCTAssertNil(engine.capturedURL, "loading a saved transcript must not touch the engine")

        vm.restartWithFreshTranscript()
        XCTAssertEqual(vm.phase, .running(progress: 0))
        await vm.waitForRunningTask()

        XCTAssertEqual(vm.phase, .done(freshTranscript))
        XCTAssertEqual(engine.capturedURL, store.mediaURL(in: dir, file: "mic.m4a"))
        XCTAssertEqual(try store.loadTranscript(from: dir), freshTranscript)
    }

    func testCancellationErrorFromEngineDoesNotSurfaceAsFailed() async throws {
        // `WhisperKitEngineLive.transcribe` now throws `CancellationError` via
        // `Task.checkCancellation()` when its `Task` was cancelled (e.g. by
        // `restartWithFreshTranscript` superseding an in-flight run). That must be a
        // silent no-op, not `.failed` — a cancelled run isn't a transcription failure,
        // and surfacing it as one would clobber whatever a newer run already put in
        // `phase`.
        let manifest = makeManifest()
        try store.create(at: dir, manifest: manifest)
        let engine = FakeTranscriptionEngine()
        engine.result = .failure(CancellationError())

        let vm = TranscriptionViewModel(projectURL: dir, manifest: manifest, store: store, engine: engine)
        vm.start()
        await vm.waitForRunningTask()

        if case .failed(let message) = vm.phase {
            XCTFail("CancellationError must not surface as .failed, got .failed(\(message))")
        }
    }
}
