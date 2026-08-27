import XCTest
import EditModel
import Transcription
@testable import Recorder

final class ProjectStoreTests: XCTestCase {
    var dir: URL!
    let store = ProjectStore()

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qreata-test-\(UUID().uuidString)/Rec.qreataproj")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir.deletingLastPathComponent())
    }

    func makeManifest() -> ProjectManifest {
        ProjectManifest.standard(duration: 10, width: 1920, height: 1080, fps: 30,
                                 hasCamera: true, hasMic: true, hasCursor: true,
                                 now: "2026-08-09T10:00:00.000Z")
    }

    func testCreateWritesManifestAndInitialEditState() throws {
        try store.create(at: dir, manifest: makeManifest())
        let manifest = try store.loadManifest(from: dir)
        XCTAssertEqual(manifest, makeManifest())
        let state = try store.loadEditState(from: dir)
        XCTAssertEqual(state.segments.first?.end, 10)
        XCTAssertEqual(state.updatedAt, "2026-08-09T10:00:00.000Z")
    }

    func testBeginRecordingAtomicallyWritesRecoverableSkeletonBeforeMediaExists() throws {
        let journal = RecordingJournal.initial(
            dimensions: Dimensions(width: 1920, height: 1080), fps: 60,
            hasCamera: true, hasMic: true, now: "2026-08-26T00:00:00.000Z")

        try store.beginRecording(at: dir, journal: journal)

        XCTAssertEqual(try store.loadRecordingJournal(from: dir), journal)
        XCTAssertEqual(try store.loadEditState(from: dir).segments.first?.end, 0)
        XCTAssertEqual(try store.loadCursorTimeline(from: dir), CursorTimeline(events: []))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("project.json").path),
                       "a recovery skeleton must not impersonate a completed project")
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertFalse(names.contains(where: { $0.contains(".tmp") }),
                       "atomic writes must not leave a visible partially-written sidecar")
    }

    func testRecordingJournalLifecycleCanBeDurablyUpdated() throws {
        var journal = RecordingJournal.initial(
            dimensions: Dimensions(width: 100, height: 100), fps: 30,
            hasCamera: false, hasMic: false, now: "created")
        try store.beginRecording(at: dir, journal: journal)

        journal.lifecycle = .finalizing
        journal.durationSeconds = 12
        journal.updatedAt = "finalizing"
        try store.updateRecordingJournal(journal, at: dir)
        XCTAssertEqual(try store.loadRecordingJournal(from: dir), journal)

        journal.lifecycle = .finalized
        journal.chunks[0].lifecycle = .finalized
        journal.updatedAt = "finalized"
        try store.updateRecordingJournal(journal, at: dir)
        XCTAssertEqual(try store.loadRecordingJournal(from: dir), journal)
    }

    func testJournalCodableKeepsStableSessionIDAndLeavesRollingFieldsOptional() throws {
        let journal = RecordingJournal.initial(
            dimensions: Dimensions(width: 100, height: 100), fps: 30,
            hasCamera: false, hasMic: false, sessionID: "session-under-test", now: "now")
        let decoded = try JSONDecoder().decode(RecordingJournal.self, from: JSONEncoder().encode(journal))
        XCTAssertEqual(decoded.sessionID, "session-under-test")
        XCTAssertNil(decoded.chunks[0].sessionStartSeconds)
        XCTAssertNil(decoded.chunks[0].sessionEndSeconds)
        XCTAssertNil(decoded.chunks[0].byteCount)

        let firstSchema = """
        {"version":1,"lifecycle":"recording","createdAt":"old","updatedAt":"old","width":1,"height":1,"fps":30,"chunks":[{"track":"systemAudio","file":"system.m4a","sequence":0,"lifecycle":"open"}]}
        """
        let legacy = try JSONDecoder().decode(RecordingJournal.self, from: Data(firstSchema.utf8))
        XCTAssertEqual(legacy.sessionID, "legacy-old")
        XCTAssertEqual(legacy.chunks[0].track, .systemAudio)
    }

    func testDiscoverRecoverableRecordingsSkipsFinalizedAndCorruptJournals() throws {
        let root = dir.deletingLastPathComponent()
        let recording = root.appendingPathComponent("recording.qreataproj")
        let finalizing = root.appendingPathComponent("finalizing.qreataproj")
        let finalized = root.appendingPathComponent("finalized.qreataproj")
        let failed = root.appendingPathComponent("failed.qreataproj")
        let recovered = root.appendingPathComponent("recovered.qreataproj")
        let corrupt = root.appendingPathComponent("corrupt.qreataproj")

        let initial = RecordingJournal.initial(dimensions: Dimensions(width: 10, height: 10), fps: 30,
                                               hasCamera: false, hasMic: false, now: "now")
        try store.beginRecording(at: recording, journal: initial)
        var midStop = initial
        midStop.lifecycle = .finalizing
        try store.beginRecording(at: finalizing, journal: midStop)
        var done = initial
        done.lifecycle = .finalized
        try store.beginRecording(at: finalized, journal: done)
        var startupFailed = initial
        startupFailed.lifecycle = .failed
        try store.beginRecording(at: failed, journal: startupFailed)
        var repaired = initial
        repaired.lifecycle = .recovered
        try store.beginRecording(at: recovered, journal: repaired)
        try FileManager.default.createDirectory(at: corrupt, withIntermediateDirectories: true)
        try Data("{bad json".utf8).write(to: corrupt.appendingPathComponent("recording.json"))

        let found = store.discoverRecoverableRecordings(in: root)
        XCTAssertEqual(found.map { $0.projectURL.lastPathComponent },
                       ["failed.qreataproj", "finalizing.qreataproj", "recording.qreataproj", "recovered.qreataproj"])
        XCTAssertEqual(found.map(\.journal.lifecycle), [.failed, .finalizing, .recording, .recovered])
    }

    func testLegacyProjectManifestStillLoadsWithoutJournal() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let legacy = """
        {"version":1,"createdAt":"old","screenFile":"screen.mp4","cameraFile":null,"micFile":null,"cursorFile":null,"durationSeconds":3,"width":100,"height":50,"fps":30}
        """
        try Data(legacy.utf8).write(to: dir.appendingPathComponent("project.json"))

        let manifest = try store.loadManifest(from: dir)
        XCTAssertEqual(manifest.version, 1)
        XCTAssertEqual(manifest.durationSeconds, 3)
        XCTAssertNil(manifest.sessionStartHostTime)
        XCTAssertThrowsError(try store.loadRecordingJournal(from: dir)) {
            XCTAssertEqual($0 as? ProjectStoreError, .noRecordingJournal(self.dir))
        }
    }

    func testCreateWritesInitialCursorLayer() throws {
        let layer = CursorLayer(enabled: false)
        try store.create(at: dir, manifest: makeManifest(), initialCursorLayer: layer)
        let state = try store.loadEditState(from: dir)
        XCTAssertEqual(state.cursorLayer, layer)
    }

    func testEditStateRoundTrip() throws {
        try store.create(at: dir, manifest: makeManifest())
        var state = try store.loadEditState(from: dir)
        state.videoPadding = 24
        try store.saveEditState(state, to: dir)
        XCTAssertEqual(try store.loadEditState(from: dir).videoPadding, 24)
    }

    func testCursorTimelineSave() throws {
        try store.create(at: dir, manifest: makeManifest())
        let timeline = CursorTimeline(events: [CursorEvent(t: 1, x: 0.5, y: 0.5, type: .down)])
        try store.saveCursorTimeline(timeline, to: dir)
        let data = try Data(contentsOf: dir.appendingPathComponent("cursor.json"))
        XCTAssertEqual(try JSONDecoder().decode(CursorTimeline.self, from: data), timeline)
    }

    func testLoadCursorTimelineRoundTripsWithSave() throws {
        try store.create(at: dir, manifest: makeManifest())
        let timeline = CursorTimeline(events: [
            CursorEvent(t: 0, x: 0.1, y: 0.2, type: .move),
            CursorEvent(t: 1, x: 0.5, y: 0.5, type: .down)
        ])
        try store.saveCursorTimeline(timeline, to: dir)

        XCTAssertEqual(try store.loadCursorTimeline(from: dir), timeline)
    }

    func testLoadCursorTimelineThrowsWhenMissing() throws {
        try store.create(at: dir, manifest: makeManifest())
        XCTAssertThrowsError(try store.loadCursorTimeline(from: dir))
    }

    func testLoadManifestErrors() throws {
        XCTAssertThrowsError(try store.loadManifest(from: dir)) {
            XCTAssertEqual($0 as? ProjectStoreError, .notAProject(self.dir))
        }
        try store.create(at: dir, manifest: makeManifest())
        try "not json".data(using: .utf8)!.write(to: dir.appendingPathComponent("project.json"))
        XCTAssertThrowsError(try store.loadManifest(from: dir)) {
            XCTAssertEqual($0 as? ProjectStoreError, .corruptManifest(self.dir))
        }
    }

    func testMediaURL() {
        XCTAssertEqual(store.mediaURL(in: dir, file: "screen.mp4"),
                       dir.appendingPathComponent("screen.mp4"))
    }

    func testHasTranscriptFalseBeforeSave() throws {
        try store.create(at: dir, manifest: makeManifest())
        XCTAssertFalse(store.hasTranscript(at: dir))
    }

    func testTranscriptSaveAndLoadRoundTrips() throws {
        try store.create(at: dir, manifest: makeManifest())
        let transcript = Transcript(locale: "ru-RU",
                                    segments: [TranscriptSegment(start: 0, end: 1.2, text: "привет")],
                                    createdAt: "2026-08-10T10:00:00.000Z")
        try store.saveTranscript(transcript, to: dir)

        XCTAssertTrue(store.hasTranscript(at: dir))
        XCTAssertEqual(try store.loadTranscript(from: dir), transcript)
    }

    func testLoadTranscriptThrowsWhenMissing() throws {
        try store.create(at: dir, manifest: makeManifest())
        XCTAssertThrowsError(try store.loadTranscript(from: dir))
    }
}
