import XCTest
import EditModel
@testable import Recorder

final class FakeRecorder: TrackRecorder {
    var started: URL?
    var stopped = false
    var failOnStart = false
    var failOnStop = false
    /// Simulates a wedged `stop()` (the fix-wave #2 repro: a track's `stop()` never
    /// returns) by sleeping far longer than `RecordingSession`'s per-track stop timeout.
    /// `Task.sleep` responds to cooperative cancellation, so once
    /// `withStopStageTimeout`'s task group cancels this task after its own timeout wins the
    /// race, this actually throws `CancellationError` promptly rather than really sleeping
    /// for an hour — the point is just that this recorder never resolves `stop()` on its
    /// own.
    var hangOnStop = false
    var startedAtHostTime: Double?
    var pauseCount = 0
    var resumeCount = 0
    func start(outputURL: URL) async throws {
        if failOnStart { throw RecordingError.deviceUnavailable("fake") }
        started = outputURL
    }
    func pause() async { pauseCount += 1 }
    func resume() async { resumeCount += 1 }
    func stop() async throws {
        // Marked before the throw/hang so callers can assert "stop was attempted" even when
        // this recorder is the one simulating a stuck/failing track.
        stopped = true
        if hangOnStop {
            try await Task.sleep(nanoseconds: 3_600 * 1_000_000_000)
        }
        if failOnStop { throw RecordingError.writerFailed("fake stop failed") }
    }
}

final class RecordingSessionTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qreata-session-\(UUID().uuidString)/Rec.qreataproj")
    }
    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir.deletingLastPathComponent())
    }

    func makeSession(camera: FakeRecorder? = nil, mic: FakeRecorder? = nil,
                     screen: FakeRecorder = FakeRecorder(),
                     clockValues: [Double] = [100, 130],
                     initialCameraLayer: CameraLayer? = nil,
                     initialCursorLayer: CursorLayer? = nil) -> RecordingSession {
        var values = clockValues
        return RecordingSession(
            store: ProjectStore(),
            tracks: RecordingTracks(screen: screen, camera: camera, mic: mic),
            configuration: RecordingConfiguration(captureCamera: camera != nil,
                                                  captureMic: mic != nil),
            initialCameraLayer: initialCameraLayer,
            initialCursorLayer: initialCursorLayer,
            clock: { values.isEmpty ? 0 : values.removeFirst() },
            now: { "2026-08-09T10:00:00.000Z" })
    }

    func testStartRoutesTracksToCanonicalFiles() async throws {
        let screen = FakeRecorder(); let camera = FakeRecorder(); let mic = FakeRecorder()
        let s = makeSession(camera: camera, mic: mic, screen: screen)
        try await s.start(projectURL: dir, dimensions: Dimensions(width: 1920, height: 1080))
        XCTAssertEqual(screen.started?.lastPathComponent, "screen.mp4")
        XCTAssertEqual(camera.started?.lastPathComponent, "camera.mp4")
        XCTAssertEqual(mic.started?.lastPathComponent, "mic.m4a")
        let journal = try ProjectStore().loadRecordingJournal(from: dir)
        XCTAssertEqual(journal.lifecycle, .recording)
        XCTAssertEqual(journal.chunks.map(\.file), ["screen.mp4", "system-audio.m4a", "camera.mp4", "mic.m4a"])
    }

    func testStopWritesProjectWithElapsedDuration() async throws {
        let s = makeSession()  // clock: start=100, stop=130 → duration 30
        try await s.start(projectURL: dir, dimensions: Dimensions(width: 1920, height: 1080))
        let url = try await s.stop()
        let manifest = try ProjectStore().loadManifest(from: url)
        XCTAssertEqual(manifest.durationSeconds, 30)
        XCTAssertEqual(manifest.width, 1920)
        XCTAssertNil(manifest.cameraFile)
        XCTAssertEqual(manifest.cursorFile, "cursor.json")
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: url.appendingPathComponent("cursor.json").path))
        let journal = try ProjectStore().loadRecordingJournal(from: url)
        XCTAssertEqual(journal.lifecycle, .finalized)
        XCTAssertEqual(journal.durationSeconds, 30)
        XCTAssertEqual(journal.chunks.map(\.lifecycle), [.finalized, .finalized])
    }

    /// `start()` now starts camera/mic BEFORE screen (perf fix — see `RecordingSession
    /// .start`'s doc comment: slow-to-negotiate tracks go first so the cheap screen track
    /// doesn't accumulate lead-in waiting on them), so a failure in a LATER track (screen)
    /// must still stop the already-started EARLIER ones (camera).
    func testStartFailureStopsAlreadyStartedTracks() async {
        let screen = FakeRecorder(); screen.failOnStart = true
        let camera = FakeRecorder()
        let s = makeSession(camera: camera, screen: screen)
        do {
            try await s.start(projectURL: dir, dimensions: Dimensions(width: 100, height: 100))
            XCTFail("expected throw")
        } catch {
            XCTAssertTrue(camera.stopped)
            let journal = try? ProjectStore().loadRecordingJournal(from: dir)
            XCTAssertEqual(journal?.lifecycle, .failed)
            XCTAssertEqual(journal?.chunks.first(where: { $0.file == "screen.mp4" })?.lifecycle, .failed)
            XCTAssertEqual(journal?.chunks.first(where: { $0.file == "camera.mp4" })?.lifecycle, .open)
            XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("edit.json").path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("cursor.json").path))
            XCTAssertEqual(ProjectStore().discoverRecoverableRecordings(in: dir.deletingLastPathComponent())
                .map { $0.projectURL.lastPathComponent }, [dir.lastPathComponent])
        }
    }

    /// Superseded ordering assertion: `start()` used to await camera/mic/screen one after
    /// another, so which one got asked to start FIRST mattered (see the old doc comment,
    /// preserved in git history). Now every track starts CONCURRENTLY (`withTaskGroup` in
    /// `RecordingSession.start`), so invocation order across tracks is no longer
    /// meaningful or guaranteed — this test now just asserts every track actually got
    /// asked to start. `testConcurrentStartRunsTracksInParallelNotSequentially` below is
    /// the one that actually proves the perf property this used to stand in for.
    func testStartAsksEveryTrackToStart() async throws {
        final class OrderTrackingRecorder: TrackRecorder {
            let name: String
            let log: OrderLog
            init(name: String, log: OrderLog) { self.name = name; self.log = log }
            var startedAtHostTime: Double?
            func start(outputURL: URL) async throws { log.record(name) }
            func stop() async throws {}
        }
        final class OrderLog: @unchecked Sendable {
            // Tracks now start CONCURRENTLY (the whole point of this fix wave), so this
            // fake's own bookkeeping has to be thread-safe too — an unguarded `append`
            // from three simultaneous tasks silently lost writes here (observed as
            // `["camera", "screen"]` missing `"mic"`), which is a race in THIS TEST helper,
            // not in `RecordingSession` itself.
            private let lock = NSLock()
            private var _order: [String] = []
            var order: [String] { lock.withLock { _order } }
            func record(_ name: String) { lock.withLock { _order.append(name) } }
        }
        let log = OrderLog()
        let screen = OrderTrackingRecorder(name: "screen", log: log)
        let camera = OrderTrackingRecorder(name: "camera", log: log)
        let mic = OrderTrackingRecorder(name: "mic", log: log)
        let s = RecordingSession(
            store: ProjectStore(),
            tracks: RecordingTracks(screen: screen, camera: camera, mic: mic),
            configuration: RecordingConfiguration(captureCamera: true, captureMic: true),
            clock: { 100 })
        try await s.start(projectURL: dir, dimensions: Dimensions(width: 100, height: 100))
        XCTAssertEqual(Set(log.order), Set(["camera", "mic", "screen"]))
    }

    /// The perf fix itself, proven directly: three tracks that each take 300ms to
    /// `start()` (simulating camera/mic/screen device negotiation) must finish in well
    /// under their 900ms SUM — sequential awaiting would take ~900ms+, concurrent
    /// (`withTaskGroup`) takes ~max(300ms) plus scheduling slack. A live repro measured
    /// 9373+688+3108=13169ms of pure sequential summing; this test is the regression
    /// guard for that never coming back.
    func testConcurrentStartRunsTracksInParallelNotSequentially() async throws {
        final class SleepyRecorder: TrackRecorder {
            let delayNanoseconds: UInt64
            init(delayMilliseconds: UInt64) { self.delayNanoseconds = delayMilliseconds * 1_000_000 }
            var startedAtHostTime: Double?
            func start(outputURL: URL) async throws {
                try await Task.sleep(nanoseconds: delayNanoseconds)
            }
            func stop() async throws {}
        }
        let screen = SleepyRecorder(delayMilliseconds: 300)
        let camera = SleepyRecorder(delayMilliseconds: 300)
        let mic = SleepyRecorder(delayMilliseconds: 300)
        let s = RecordingSession(
            store: ProjectStore(),
            tracks: RecordingTracks(screen: screen, camera: camera, mic: mic),
            configuration: RecordingConfiguration(captureCamera: true, captureMic: true),
            clock: { 100 })
        let started = Date()
        try await s.start(projectURL: dir, dimensions: Dimensions(width: 100, height: 100))
        let elapsedMillis = Date().timeIntervalSince(started) * 1000
        XCTAssertLessThan(elapsedMillis, 900,
            "three 300ms tracks starting concurrently must finish well under their 900ms sum (measured \(elapsedMillis)ms)")
    }

    func testStopCarriesTrackHostTimeAnchorsIntoManifest() async throws {
        let screen = FakeRecorder(); let camera = FakeRecorder(); let mic = FakeRecorder()
        let s = makeSession(camera: camera, mic: mic, screen: screen, clockValues: [100, 130])
        try await s.start(projectURL: dir, dimensions: Dimensions(width: 1920, height: 1080))
        screen.startedAtHostTime = 101.5
        camera.startedAtHostTime = 102.25
        mic.startedAtHostTime = 100.75
        let url = try await s.stop()
        let manifest = try ProjectStore().loadManifest(from: url)
        XCTAssertEqual(manifest.sessionStartHostTime, 100)
        XCTAssertEqual(manifest.screenStartHostTime, 101.5)
        XCTAssertEqual(manifest.cameraStartHostTime, 102.25)
        XCTAssertEqual(manifest.micStartHostTime, 100.75)
    }

    /// The fix-wave repro: the screen track's `stop()` throws (representing a stuck/failed
    /// stop) — `stop()` must still attempt the other tracks and still persist the manifest
    /// and cursor timeline for whatever files exist. Updated for the incident-driven fix
    /// (`RecordingOutcomeAggregator`): since camera+mic DID succeed, this is now a
    /// `.partial` verdict, not a hard failure — `stop()` must NOT throw (the old behavior,
    /// asserted here before this fix, collapsed exactly this shape of failure into "the
    /// whole recording is lost" even though most of it was fine) and must return the
    /// project URL with `lastStopWarning` describing what went wrong.
    func testStopPersistsManifestAndReturnsURLWithWarningWhenOneTrackFailsButOthersSucceed() async throws {
        let screen = FakeRecorder(); screen.failOnStop = true
        let camera = FakeRecorder(); let mic = FakeRecorder()
        let s = makeSession(camera: camera, mic: mic, screen: screen)
        try await s.start(projectURL: dir, dimensions: Dimensions(width: 1920, height: 1080))

        let url = try await s.stop()
        XCTAssertEqual(url, dir)
        XCTAssertNotNil(s.lastStopWarning)

        XCTAssertTrue(screen.stopped)
        XCTAssertTrue(camera.stopped)
        XCTAssertTrue(mic.stopped)

        let manifest = try ProjectStore().loadManifest(from: dir)
        XCTAssertEqual(manifest.durationSeconds, 30)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: dir.appendingPathComponent("cursor.json").path))
    }

    /// A session with ONLY a screen track (no camera/mic) whose `stop()` fails has NOTHING
    /// usable left — this is the one case that must still surface as an outright failure
    /// (`RecordingStopVerdict.totalFailure`), not a partial success.
    func testStopThrowsWhenTheOnlyTrackFails() async throws {
        let screen = FakeRecorder(); screen.failOnStop = true
        let s = makeSession(screen: screen)
        try await s.start(projectURL: dir, dimensions: Dimensions(width: 1920, height: 1080))

        do {
            _ = try await s.stop()
            XCTFail("expected throw")
        } catch {
            // A `.writerFailed` describing the sole track's failure should surface — exact
            // message isn't load-bearing, only that it throws when nothing is usable.
            XCTAssertNotNil(error as? RecordingError)
        }
    }

    /// Live repro #2 (via `FileLog`): `RecordingSession.stop()` hung with no further log
    /// output once it reached a track's `stop()` — that call itself had no timeout at all
    /// guarding it. `stop()` must now bound each track's `stop()` (6s, well under the 10s
    /// bound asserted here) and still attempt every remaining track and still persist the
    /// manifest. Since camera+mic succeed here, this is a `.partial` verdict — `stop()`
    /// returns normally (with `lastStopWarning` set) instead of throwing, same updated
    /// contract as the track-throws-synchronously case above.
    func testStopTimesOutAHangingTrackWithinBoundedTimeAndStillPersistsManifest() async throws {
        let screen = FakeRecorder(); screen.hangOnStop = true
        let camera = FakeRecorder(); let mic = FakeRecorder()
        let s = makeSession(camera: camera, mic: mic, screen: screen)
        try await s.start(projectURL: dir, dimensions: Dimensions(width: 1920, height: 1080))

        let started = Date()
        let url = try await s.stop()
        XCTAssertEqual(url, dir)
        XCTAssertNotNil(s.lastStopWarning)
        let elapsed = Date().timeIntervalSince(started)

        XCTAssertLessThan(elapsed, 10, "a wedged track must not hang RecordingSession.stop()")
        XCTAssertTrue(screen.stopped)
        XCTAssertTrue(camera.stopped)
        XCTAssertTrue(mic.stopped)

        let manifest = try ProjectStore().loadManifest(from: dir)
        XCTAssertEqual(manifest.durationSeconds, 30)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: dir.appendingPathComponent("cursor.json").path))
    }

    /// Task 8: a virtual-background effect chosen before recording (`RecorderViewModel
    /// .cameraBackground`) becomes the recorded project's initial `cameraLayer` — plumbed
    /// through as `RecordingSession`'s `initialCameraLayer` init parameter (built by
    /// `SessionHandleLive` from `RecordingConfiguration.cameraBackground`, not this type's
    /// concern) and written into `edit.json` by `ProjectStore.create` on `stop()`.
    func testStopWritesInitialCameraLayerIntoEditState() async throws {
        let camera = FakeRecorder()
        let layer = CameraLayer(enabled: true, shape: .circle, x: 85, y: 85, size: 20,
                                hiddenRanges: [], background: .blur(intensity: 0.7))
        let s = makeSession(camera: camera, initialCameraLayer: layer)
        try await s.start(projectURL: dir, dimensions: Dimensions(width: 1920, height: 1080))

        let url = try await s.stop()

        let state = try ProjectStore().loadEditState(from: url)
        XCTAssertEqual(state.cameraLayer, layer)
    }

    func testStopWritesInitialCursorLayerIntoEditState() async throws {
        let layer = CursorLayer(enabled: false)
        let s = makeSession(initialCursorLayer: layer)
        try await s.start(projectURL: dir, dimensions: Dimensions(width: 1920, height: 1080))

        let url = try await s.stop()

        let state = try ProjectStore().loadEditState(from: url)
        XCTAssertEqual(state.cursorLayer, layer)
    }

    /// Default (`nil`) leaves `edit.json`'s `cameraLayer` unset, exactly like before this
    /// parameter existed — no camera recorded, or no effect chosen.
    func testStopWithoutInitialCameraLayerLeavesEditStateCameraLayerNil() async throws {
        let s = makeSession()
        try await s.start(projectURL: dir, dimensions: Dimensions(width: 1920, height: 1080))

        let url = try await s.stop()

        let state = try ProjectStore().loadEditState(from: url)
        XCTAssertNil(state.cameraLayer)
    }

    func testCursorEventsLandInSavedTimeline() async throws {
        let s = makeSession(clockValues: [100, 105, 130])  // start, elapsed, stop
        try await s.start(projectURL: dir, dimensions: Dimensions(width: 100, height: 100))
        s.cursor.recordClick(t: s.elapsed(), x: 0.5, y: 0.5, down: true)  // t = 5
        let url = try await s.stop()
        let data = try Data(contentsOf: url.appendingPathComponent("cursor.json"))
        let timeline = try JSONDecoder().decode(CursorTimeline.self, from: data)
        XCTAssertEqual(timeline.events.map(\.t), [5])
    }
}
