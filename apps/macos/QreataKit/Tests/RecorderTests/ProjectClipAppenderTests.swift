import XCTest
import EditModel
import Transcription
@testable import Recorder

final class ProjectClipAppenderTests: XCTestCase {
    private var root: URL!
    private let store = ProjectStore()

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("qreata-append-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    func testAppendMergesTracksCursorAndEditTimelineThenRemovesSource() async throws {
        let target = root.appendingPathComponent("target.qreataproj")
        let source = root.appendingPathComponent("source.qreataproj")
        try makeModernProject(at: target, duration: 2, name: "one", cursorTime: 1)
        try makeModernProject(at: source, duration: 3, name: "two", cursorTime: 0.5)

        let result = try await ProjectClipAppender().append(sourceProjectURL: source, to: target)

        XCTAssertEqual(result, target)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        let manifest = try store.loadManifest(from: target)
        XCTAssertEqual(manifest.version, 2)
        XCTAssertEqual(manifest.durationSeconds, 5, accuracy: 0.0001)
        let screen = try XCTUnwrap(manifest.mediaTracks?.first(where: { $0.role == .screen })?.chunks)
        XCTAssertEqual(screen.count, 2)
        XCTAssertEqual(screen[1].relativePath.split(separator: "/").prefix(1).first, "takes")
        XCTAssertEqual(screen[1].sessionStart, 2, accuracy: 0.0001)
        XCTAssertEqual(screen[1].sessionEnd, 5, accuracy: 0.0001)
        XCTAssertEqual(screen[1].sequence, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.appendingPathComponent(screen[1].relativePath).path))
        XCTAssertEqual(try store.loadEditState(from: target).segments.map(\.end), [2, 5])
        XCTAssertEqual(try store.loadCursorTimeline(from: target).events.map(\.t), [1, 2.5])
    }

    func testAppendRejectsLegacyTargetWithoutTouchingSource() async throws {
        let target = root.appendingPathComponent("target.qreataproj")
        let source = root.appendingPathComponent("source.qreataproj")
        let legacy = ProjectManifest.standard(duration: 2, width: 100, height: 100, fps: 30,
                                              hasCamera: false, hasMic: false, hasCursor: false, now: "now")
        try store.create(at: target, manifest: legacy)
        try makeModernProject(at: source, duration: 1, name: "two", cursorTime: 0)

        do {
            _ = try await ProjectClipAppender().append(sourceProjectURL: source, to: target)
            XCTFail("expected migration refusal")
        } catch let error as ProjectClipAppendError {
            XCTAssertEqual(error, .targetNeedsChunkTimeline)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(try store.loadManifest(from: target), legacy)
    }

    func testAppendRejectsDifferentCanvasWithoutTouchingEitherProject() async throws {
        let target = root.appendingPathComponent("target.qreataproj")
        let source = root.appendingPathComponent("source.qreataproj")
        try makeModernProject(at: target, duration: 2, name: "one", cursorTime: 1)
        try makeModernProject(at: source, duration: 3, name: "two", cursorTime: 1, width: 200)

        do {
            _ = try await ProjectClipAppender().append(sourceProjectURL: source, to: target)
            XCTFail("expected incompatible format")
        } catch let error as ProjectClipAppendError {
            XCTAssertEqual(error, .incompatibleFormat)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(try store.loadManifest(from: target).durationSeconds, 2)
    }

    func testAppendKeepsExistingTranscriptForPostCommitTakeTranscription() async throws {
        let target = root.appendingPathComponent("target.qreataproj")
        let source = root.appendingPathComponent("source.qreataproj")
        try makeModernProject(at: target, duration: 2, name: "one", cursorTime: 1)
        try makeModernProject(at: source, duration: 3, name: "two", cursorTime: 0.5)
        let transcript = Transcript(locale: "ru-RU", segments: [TranscriptSegment(start: 0, end: 1, text: "старое")],
                                    createdAt: "now", timebase: MicTimebase.sessionMarker)
        try store.saveTranscript(transcript, to: target)

        let result = try await ProjectClipAppender().appendDetails(sourceProjectURL: source, to: target)

        XCTAssertEqual(result.sessionOffset, 2, accuracy: 0.0001)
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.takeProjectURL.path))
        XCTAssertEqual(try store.loadTranscript(from: target), transcript)
    }

    func testEditTransformFailureRollsBackCopiedTakeAndLeavesProjectsUntouched() async throws {
        let target = root.appendingPathComponent("target.qreataproj")
        let source = root.appendingPathComponent("source.qreataproj")
        try makeModernProject(at: target, duration: 2, name: "one", cursorTime: 1)
        try makeModernProject(at: source, duration: 1, name: "two", cursorTime: 0)
        let oldManifest = try store.loadManifest(from: target)
        let oldEdit = try store.loadEditState(from: target)

        do {
            _ = try await ProjectClipAppender().appendDetails(
                sourceProjectURL: source, to: target,
                editStateTransform: { _, _, _ in throw TransformFailure() })
            XCTFail("expected transform failure")
        } catch is TransformFailure {
            // expected
        }

        XCTAssertEqual(try store.loadManifest(from: target), oldManifest)
        XCTAssertEqual(try store.loadEditState(from: target), oldEdit)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        let takes = target.appendingPathComponent("takes")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: takes.path), [])
    }

    private func makeModernProject(at url: URL, duration: Double, name: String, cursorTime: Double,
                                   width: Int = 100) throws {
        let file = "screen-\(name).mp4"
        let chunk = MediaChunkDescriptor(relativePath: file, sequence: 0, sessionStart: 0,
                                         sessionEnd: duration, mediaDuration: duration, state: .sealed)
        var manifest = ProjectManifest.standard(duration: duration, width: width, height: 100, fps: 30,
                                                hasCamera: false, hasMic: false, hasCursor: true, now: name)
        manifest.mediaTracks = [MediaTrackDescriptor(role: .screen, chunks: [chunk])]
        try store.create(at: url, manifest: manifest)
        try Data("placeholder".utf8).write(to: url.appendingPathComponent(file))
        try store.saveCursorTimeline(CursorTimeline(events: [CursorEvent(t: cursorTime, x: 0.5, y: 0.5, type: .down)]),
                                     to: url)
    }

    private struct TransformFailure: Error {}
}
