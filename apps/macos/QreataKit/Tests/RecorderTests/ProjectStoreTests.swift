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
