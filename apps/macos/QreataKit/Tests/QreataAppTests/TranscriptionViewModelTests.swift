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

        // No `micStartHostTime`/`sessionStartHostTime` on this manifest -> leadIn 0, so
        // times are numerically unchanged, but the result is still stamped as session
        // time (see `testStartShiftsSegmentAndWordTimesToSessionTime` for a manifest
        // with real anchors, where the numbers actually move).
        let expected = Transcript(locale: "ru-RU",
                                  segments: [TranscriptSegment(start: 0, end: 1, text: "привет")],
                                  createdAt: "2026-08-10T10:00:00.000Z", timebase: MicTimebase.sessionMarker)
        XCTAssertEqual(vm.phase, .done(expected))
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

        let saved = try store.loadTranscript(from: dir)
        XCTAssertEqual(saved.timebase, MicTimebase.sessionMarker)
        XCTAssertEqual(saved.segments, transcript.segments)
    }

    /// The engine returns raw mic-file-time segments/words; `start()` must shift them
    /// to session time (`fileTime - leadIn`) before saving/publishing — this is the core
    /// fix for word cuts landing `micLeadIn` seconds late.
    func testStartShiftsSegmentAndWordTimesToSessionTime() async throws {
        // Mic started 3s before session start (the normal Qreata case, per
        // `MicLeadInRecovery`'s doc comment) -> leadIn = 3 -> sessionTime = fileTime - 3.
        let manifest = ProjectManifest.standard(duration: 10, width: 1920, height: 1080, fps: 30,
                                                 hasCamera: false, hasMic: true, hasCursor: false,
                                                 now: "2026-08-10T10:00:00.000Z",
                                                 micStartHostTime: 97, sessionStartHostTime: 100)
        try store.create(at: dir, manifest: manifest)
        let engine = FakeTranscriptionEngine()
        let transcript = Transcript(locale: "ru-RU",
                                    segments: [TranscriptSegment(start: 5, end: 7, text: "привет",
                                                                 words: [TranscriptWord(start: 5, end: 5.5, text: "привет")])],
                                    createdAt: "2026-08-10T10:00:00.000Z")
        engine.result = .success(transcript)

        let vm = TranscriptionViewModel(projectURL: dir, manifest: manifest, store: store, engine: engine)
        vm.start()
        await vm.waitForRunningTask()

        guard case .done(let result) = vm.phase else { return XCTFail("expected .done") }
        XCTAssertEqual(result.timebase, MicTimebase.sessionMarker)
        XCTAssertEqual(result.segments[0].start, 2)
        XCTAssertEqual(result.segments[0].end, 4)
        XCTAssertEqual(result.segments[0].words?[0].start, 2)
        XCTAssertEqual(result.segments[0].words?[0].end, 2.5)
    }

    func testStartLoadsExistingTranscriptWithoutRunningEngine() async throws {
        let manifest = makeManifest()
        try store.create(at: dir, manifest: manifest)
        // Already marked as session time (e.g. saved by the current code) — must load
        // unchanged, with no re-shift.
        let saved = Transcript(locale: "ru-RU", segments: [TranscriptSegment(start: 0, end: 2, text: "уже есть")],
                               createdAt: "2026-08-10T09:00:00.000Z", timebase: MicTimebase.sessionMarker)
        try store.saveTranscript(saved, to: dir)

        let engine = FakeTranscriptionEngine()
        let vm = TranscriptionViewModel(projectURL: dir, manifest: manifest, store: store, engine: engine)
        vm.start()

        XCTAssertEqual(vm.phase, .done(saved))
        XCTAssertNil(engine.capturedURL)
    }

    func testReloadSavedTranscriptPublishesBackgroundAppendResult() throws {
        let manifest = makeManifest()
        try store.create(at: dir, manifest: manifest)
        let old = Transcript(locale: "ru-RU",
                             segments: [TranscriptSegment(start: 0, end: 1, text: "старое")],
                             createdAt: "old", timebase: MicTimebase.sessionMarker)
        try store.saveTranscript(old, to: dir)
        let vm = TranscriptionViewModel(projectURL: dir, manifest: manifest, store: store,
                                        engine: FakeTranscriptionEngine())
        vm.start()

        let merged = Transcript(locale: "ru-RU",
                                segments: old.segments + [TranscriptSegment(start: 10, end: 11, text: "новое")],
                                createdAt: "new", timebase: MicTimebase.sessionMarker)
        try store.saveTranscript(merged, to: dir)
        vm.reloadSavedTranscript()

        XCTAssertEqual(vm.phase, .done(merged))
    }

    /// A legacy `transcript.json` (written before `Transcript.timebase` existed, so
    /// `timebase == nil`) has its times in raw mic-file time. Loading it must shift it to
    /// session time exactly once and re-save the shifted result, so every later load in
    /// this project is already marked and doesn't shift again.
    func testStartMigratesLegacyTranscriptToSessionTimeOnLoadAndResaves() async throws {
        let manifest = ProjectManifest.standard(duration: 10, width: 1920, height: 1080, fps: 30,
                                                 hasCamera: false, hasMic: true, hasCursor: false,
                                                 now: "2026-08-10T10:00:00.000Z",
                                                 micStartHostTime: 97, sessionStartHostTime: 100)
        try store.create(at: dir, manifest: manifest)
        let legacy = Transcript(locale: "ru-RU",
                                segments: [TranscriptSegment(start: 5, end: 7, text: "старое",
                                                             words: [TranscriptWord(start: 5, end: 5.5, text: "старое")])],
                                createdAt: "2026-08-10T09:00:00.000Z")
        XCTAssertNil(legacy.timebase, "precondition: this is a pre-marker legacy transcript")
        try store.saveTranscript(legacy, to: dir)

        let engine = FakeTranscriptionEngine()
        let vm = TranscriptionViewModel(projectURL: dir, manifest: manifest, store: store, engine: engine)
        vm.start()

        guard case .done(let result) = vm.phase else { return XCTFail("expected .done") }
        XCTAssertEqual(result.timebase, MicTimebase.sessionMarker)
        XCTAssertEqual(result.segments[0].start, 2)
        XCTAssertEqual(result.segments[0].end, 4)
        XCTAssertEqual(result.segments[0].words?[0].start, 2)

        // Re-saved shifted, so re-opening the project loads the already-migrated
        // transcript rather than re-shifting (which would double-subtract leadIn).
        let onDisk = try store.loadTranscript(from: dir)
        XCTAssertEqual(onDisk.timebase, MicTimebase.sessionMarker)
        XCTAssertEqual(onDisk.segments[0].start, 2)

        let vm2 = TranscriptionViewModel(projectURL: dir, manifest: manifest, store: store, engine: engine)
        vm2.start()
        XCTAssertEqual(vm2.phase, .done(onDisk), "already-marked transcript must not be shifted again")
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
        // `oldTranscript` predates `timebase`; loading it migrates+resaves with leadIn 0
        // (no host-time anchors on this manifest), so times are unchanged numerically but
        // the marker is now stamped.
        let migratedOld = Transcript(locale: oldTranscript.locale, segments: oldTranscript.segments,
                                     createdAt: oldTranscript.createdAt, timebase: MicTimebase.sessionMarker)
        XCTAssertEqual(vm.phase, .done(migratedOld))
        XCTAssertNil(engine.capturedURL, "loading a saved transcript must not touch the engine")

        vm.restartWithFreshTranscript()
        XCTAssertEqual(vm.phase, .running(progress: 0))
        await vm.waitForRunningTask()

        let shiftedFresh = Transcript(locale: freshTranscript.locale, segments: freshTranscript.segments,
                                      createdAt: freshTranscript.createdAt, timebase: MicTimebase.sessionMarker)
        XCTAssertEqual(vm.phase, .done(shiftedFresh))
        XCTAssertEqual(engine.capturedURL, store.mediaURL(in: dir, file: "mic.m4a"))
        XCTAssertEqual(try store.loadTranscript(from: dir), shiftedFresh)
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
