import XCTest
import EditModel
@testable import Recorder

/// Covers `RecordingSession.pause()`/`resume()`: the session clock must exclude paused
/// time, tracks must be told to pause/resume, and a cursor event recorded mid-pause must
/// see the elapsed time frozen at the moment the pause opened. Clock arrays are sized to
/// exactly the number of legitimate `clock()` calls a scenario makes (mirrors
/// `RecordingSessionTests`'s accounting style) — an extra/missing call shows up as a wrong
/// (or exhausted-to-zero) reading rather than being silently absorbed.
final class RecordingSessionPauseTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qreata-pause-\(UUID().uuidString)/Rec.qreataproj")
    }
    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir.deletingLastPathComponent())
    }

    func makeSession(camera: FakeRecorder? = nil, mic: FakeRecorder? = nil,
                     screen: FakeRecorder = FakeRecorder(),
                     clockValues: [Double]) -> RecordingSession {
        var values = clockValues
        return RecordingSession(
            store: ProjectStore(),
            tracks: RecordingTracks(screen: screen, camera: camera, mic: mic),
            configuration: RecordingConfiguration(captureCamera: camera != nil,
                                                  captureMic: mic != nil),
            clock: { values.isEmpty ? 0 : values.removeFirst() },
            now: { "2026-08-10T10:00:00.000Z" })
    }

    /// start@100, pause@105, resume@108, stop@110 → 3s paused excluded from 10s wall time
    /// leaves a 7s manifest duration.
    func testPauseResumeStopExcludesPausedIntervalFromDuration() async throws {
        let s = makeSession(clockValues: [100, 105, 108, 110])
        try await s.start(projectURL: dir, dimensions: Dimensions(width: 100, height: 100))
        await s.pause()
        await s.resume()
        let url = try await s.stop()
        let manifest = try ProjectStore().loadManifest(from: url)
        XCTAssertEqual(manifest.durationSeconds, 7)
    }

    /// A second `pause()` while already paused must be a total no-op: no extra `clock()`
    /// read (the guard sits before the clock call) and no extra track `pause()` call. Proven
    /// by an array sized to exactly the legitimate calls — if the guard fired late, `resume()`
    /// and `stop()` below would consume the wrong entries and the asserted duration would be
    /// off.
    func testDoublePauseIsNoOpAndConsumesNoExtraClockTick() async throws {
        let screen = FakeRecorder()
        let s = makeSession(screen: screen, clockValues: [100, 105, 108, 110])
        try await s.start(projectURL: dir, dimensions: Dimensions(width: 100, height: 100))
        await s.pause()
        await s.pause()
        XCTAssertEqual(screen.pauseCount, 1)
        XCTAssertTrue(s.isPaused)
        await s.resume()
        let url = try await s.stop()
        let manifest = try ProjectStore().loadManifest(from: url)
        XCTAssertEqual(manifest.durationSeconds, 7)
    }

    /// `resume()` while not paused is a no-op — no track `resume()` call.
    func testResumeIsNoOpWhenNotPaused() async throws {
        let screen = FakeRecorder()
        let s = makeSession(screen: screen, clockValues: [100])
        try await s.start(projectURL: dir, dimensions: Dimensions(width: 100, height: 100))
        await s.resume()
        XCTAssertEqual(screen.resumeCount, 0)
        XCTAssertFalse(s.isPaused)
    }

    /// `pause()` before the session has started is a no-op.
    func testPauseIsNoOpWhenNotRecording() async {
        let screen = FakeRecorder()
        let s = makeSession(screen: screen, clockValues: [])
        await s.pause()
        XCTAssertEqual(screen.pauseCount, 0)
        XCTAssertFalse(s.isPaused)
    }

    /// Stopping while still paused must freeze the manifest duration at the moment the pause
    /// opened (`pauseStart − start`), not extend it to cover time spent paused.
    func testStopWhilePausedFreezesDurationAtPauseStart() async throws {
        let s = makeSession(clockValues: [100, 105, 110])
        try await s.start(projectURL: dir, dimensions: Dimensions(width: 100, height: 100))
        await s.pause()
        let url = try await s.stop()
        let manifest = try ProjectStore().loadManifest(from: url)
        XCTAssertEqual(manifest.durationSeconds, 5)
    }

    /// `pause()`/`resume()` on the session must propagate to every active track, not just
    /// the screen.
    func testPauseResumePropagatesToEveryTrack() async throws {
        let screen = FakeRecorder(); let camera = FakeRecorder(); let mic = FakeRecorder()
        let s = makeSession(camera: camera, mic: mic, screen: screen,
                             clockValues: [100, 105, 108])
        try await s.start(projectURL: dir, dimensions: Dimensions(width: 100, height: 100))
        await s.pause()
        await s.resume()
        for track in [screen, camera, mic] {
            XCTAssertEqual(track.pauseCount, 1)
            XCTAssertEqual(track.resumeCount, 1)
        }
    }

    func testPauseCheckpointsCursorTimelineBeforeStop() async throws {
        let s = makeSession(clockValues: [100, 105, 108])
        try await s.start(projectURL: dir, dimensions: Dimensions(width: 100, height: 100))
        s.cursor.recordClick(t: 2, x: 0.4, y: 0.6, down: true)

        await s.pause()

        XCTAssertEqual(try ProjectStore().loadCursorTimeline(from: dir), s.cursor.timeline)
        let journal = try ProjectStore().loadRecordingJournal(from: dir)
        XCTAssertEqual(journal.lifecycle, .paused)
        XCTAssertEqual(journal.durationSeconds, 5)

        await s.resume()
        XCTAssertEqual(try ProjectStore().loadRecordingJournal(from: dir).lifecycle, .recording)
    }

    /// A cursor event timestamped via `elapsed()` while paused must see the *frozen* value —
    /// same reading no matter how many times `elapsed()` is called before `resume()`, even
    /// though the injected clock keeps advancing underneath it (999 stands in for "whatever
    /// real time has passed", deliberately far from anything else in this test, to prove the
    /// returned value doesn't depend on it).
    func testCursorEventDuringPauseGetsFrozenElapsedValue() async throws {
        let s = makeSession(clockValues: [100, 105, 999, 999])
        try await s.start(projectURL: dir, dimensions: Dimensions(width: 100, height: 100))
        await s.pause()
        let first = s.elapsed()
        let second = s.elapsed()
        XCTAssertEqual(first, 5)
        XCTAssertEqual(second, 5)
    }
}
