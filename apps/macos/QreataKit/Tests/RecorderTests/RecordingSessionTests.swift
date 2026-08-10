import XCTest
import EditModel
@testable import Recorder

final class FakeRecorder: TrackRecorder {
    var started: URL?
    var stopped = false
    var failOnStart = false
    var failOnStop = false
    var startedAtHostTime: Double?
    func start(outputURL: URL) async throws {
        if failOnStart { throw RecordingError.deviceUnavailable("fake") }
        started = outputURL
    }
    func stop() async throws {
        // Marked before the throw so callers can assert "stop was attempted" even when
        // this recorder is the one simulating a stuck/failing track.
        stopped = true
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
                     clockValues: [Double] = [100, 130]) -> RecordingSession {
        var values = clockValues
        return RecordingSession(
            store: ProjectStore(),
            tracks: RecordingTracks(screen: screen, camera: camera, mic: mic),
            configuration: RecordingConfiguration(captureCamera: camera != nil,
                                                  captureMic: mic != nil),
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
    }

    func testStartFailureStopsAlreadyStartedTracks() async {
        let screen = FakeRecorder()
        let camera = FakeRecorder(); camera.failOnStart = true
        let s = makeSession(camera: camera, screen: screen)
        do {
            try await s.start(projectURL: dir, dimensions: Dimensions(width: 100, height: 100))
            XCTFail("expected throw")
        } catch {
            XCTAssertTrue(screen.stopped)
        }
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
    /// stop) — `stop()` must still attempt the other tracks, still persist the manifest and
    /// cursor timeline for whatever files exist, and only then rethrow the first error,
    /// instead of leaving the project directory without a `project.json` at all.
    func testStopPersistsManifestForRemainingTracksThenRethrowsWhenATrackStopFails() async throws {
        let screen = FakeRecorder(); screen.failOnStop = true
        let camera = FakeRecorder(); let mic = FakeRecorder()
        let s = makeSession(camera: camera, mic: mic, screen: screen)
        try await s.start(projectURL: dir, dimensions: Dimensions(width: 1920, height: 1080))

        do {
            _ = try await s.stop()
            XCTFail("expected throw")
        } catch {
            XCTAssertEqual(error as? RecordingError, .writerFailed("fake stop failed"))
        }

        XCTAssertTrue(screen.stopped)
        XCTAssertTrue(camera.stopped)
        XCTAssertTrue(mic.stopped)

        let manifest = try ProjectStore().loadManifest(from: dir)
        XCTAssertEqual(manifest.durationSeconds, 30)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: dir.appendingPathComponent("cursor.json").path))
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
