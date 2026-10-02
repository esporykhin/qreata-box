import XCTest
import EditModel
import Transcription
@testable import Recorder

final class ProjectTakeReplacerTests: XCTestCase {
    private var root: URL!
    private let store = ProjectStore()

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("qreata-replace-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    func testReplaceAppendsAllTracksAndSplicesNewTakeIntoSelectedEditedPosition() async throws {
        let target = root.appendingPathComponent("target.qreataproj")
        let source = root.appendingPathComponent("source.qreataproj")
        try makeProject(at: target, duration: 4, name: "old", cursorTime: 1)
        try makeProject(at: source, duration: 3, name: "new", cursorTime: 0.5)
        var state = try store.loadEditState(from: target)
        state.segments = [EditSegment(id: "first", start: 0, end: 2),
                          EditSegment(id: "replace", start: 2, end: 4)]
        try store.saveEditState(state, to: target)
        let transcript = Transcript(locale: "en-US", segments: [TranscriptSegment(start: 2.2, end: 3, text: "old")],
                                    createdAt: "now", timebase: MicTimebase.sessionMarker)
        try store.saveTranscript(transcript, to: target)

        let result = try await ProjectTakeReplacer().replaceDetails(
            sourceProjectURL: source, to: target, replacingSegmentID: "replace")

        XCTAssertEqual(result.replacedSessionRange, TimeRange(start: 2, end: 4))
        XCTAssertEqual(result.appendedClip.sessionOffset, 4, accuracy: 0.0001)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.appendedClip.takeProjectURL.path))

        let manifest = try store.loadManifest(from: target)
        XCTAssertEqual(manifest.durationSeconds, 7, accuracy: 0.0001)
        for role in [MediaTrackRole.screen, .camera, .microphone, .systemAudio] {
            let chunks = try XCTUnwrap(manifest.mediaTracks?.first(where: { $0.role == role })?.chunks)
            XCTAssertEqual(chunks.count, 2, "\(role)")
            XCTAssertEqual(chunks[1].sessionStart, 4, accuracy: 0.0001)
            XCTAssertEqual(chunks[1].sessionEnd, 7, accuracy: 0.0001)
            XCTAssertTrue(chunks[1].relativePath.hasPrefix("takes/"))
        }
        XCTAssertEqual(try store.loadEditState(from: target).segments,
                       [EditSegment(id: "first", start: 0, end: 2),
                        EditSegment(id: "replace", start: 4, end: 6)])
        XCTAssertEqual(Timeline.editedDuration(try store.loadEditState(from: target).segments), 4, accuracy: 0.0001)
        // Transcript and cursor remain in raw session time.  The newly appended cursor
        // becomes visible through the replacement segment; the old transcript is hidden
        // because its original source range is no longer in EditState.segments.
        XCTAssertEqual(try store.loadTranscript(from: target), transcript)
        XCTAssertEqual(try store.loadCursorTimeline(from: target).events.map(\.t), [1, 4.5])
    }

    func testVideoOnlyReplacementPreservesSegmentsAudioAndRemovesOverlappingFreeze() async throws {
        let target = root.appendingPathComponent("target.qreataproj")
        let source = root.appendingPathComponent("source.qreataproj")
        try makeProject(at: target, duration: 6, name: "old", cursorTime: 1)
        try makeProject(at: source, duration: 2, name: "new", cursorTime: 0.5)
        var state = try store.loadEditState(from: target)
        state.segments = [EditSegment(id: "first", start: 0, end: 2),
                          EditSegment(id: "replace", start: 2, end: 4),
                          EditSegment(id: "last", start: 4, end: 6)]
        state.screenFreezeRanges = [TimeRange(start: 1, end: 5)]
        try store.saveEditState(state, to: target)
        _ = try await ProjectTakeReplacer().replaceVideoOnly(sourceProjectURL: source, to: target,
            range: TimeRange(start: 2, end: 4))
        let result = try store.loadEditState(from: target)
        XCTAssertEqual(result.segments, state.segments)
        XCTAssertEqual(Timeline.editedDuration(result.segments), 6)
        XCTAssertEqual(result.trackMediaEdits?.count, 1)
        XCTAssertEqual(result.trackMediaEdits?.first?.role, .screen)
        XCTAssertEqual(result.trackMediaEdits?.first?.sourceStart, 6)
        XCTAssertEqual(result.screenFreezeRanges, [TimeRange(start: 1, end: 2), TimeRange(start: 4, end: 5)])
        XCTAssertEqual(result.screenImageTime(at: 2.5), 6.5)
        XCTAssertEqual(result.screenImageTime(at: 5.5), 5.5)
    }

    func testRangeCrossingVisibleSegmentsLeavesBothProjectsUntouched() async throws {
        let target = root.appendingPathComponent("target.qreataproj")
        let source = root.appendingPathComponent("source.qreataproj")
        try makeProject(at: target, duration: 4, name: "old", cursorTime: 1)
        try makeProject(at: source, duration: 2, name: "new", cursorTime: 0)
        var state = try store.loadEditState(from: target)
        state.segments = [EditSegment(id: "first", start: 0, end: 2),
                          EditSegment(id: "second", start: 2, end: 4)]
        try store.saveEditState(state, to: target)
        let originalManifest = try store.loadManifest(from: target)

        do {
            _ = try await ProjectTakeReplacer().replaceDetails(
                sourceProjectURL: source, to: target, replacingSessionRange: TimeRange(start: 1, end: 3))
            XCTFail("expected whole-segment validation")
        } catch let error as ProjectTakeReplaceError {
            XCTAssertEqual(error, .replacementMustBeInsideOneEditSegment)
        }
        XCTAssertEqual(try store.loadManifest(from: target), originalManifest)
        XCTAssertEqual(try store.loadEditState(from: target), state)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testMiddleRangeKeepsPrefixAndSuffixInEditedOrder() async throws {
        let target = root.appendingPathComponent("target.qreataproj")
        let source = root.appendingPathComponent("source.qreataproj")
        try makeProject(at: target, duration: 6, name: "old", cursorTime: 1)
        try makeProject(at: source, duration: 2, name: "new", cursorTime: 0)
        var state = try store.loadEditState(from: target)
        state.segments = [EditSegment(id: "take", start: 0, end: 6)]
        try store.saveEditState(state, to: target)

        let result = try await ProjectTakeReplacer().replaceDetails(
            sourceProjectURL: source, to: target, replacingSessionRange: TimeRange(start: 2, end: 4))

        let segments = try store.loadEditState(from: target).segments
        XCTAssertEqual(segments.count, 3)
        XCTAssertEqual(segments[0], EditSegment(id: "take", start: 0, end: 2))
        XCTAssertEqual(segments[1], EditSegment(id: result.replacedSegmentID, start: 6, end: 8))
        XCTAssertTrue(segments[1].id.hasPrefix("replace-"))
        XCTAssertEqual(segments[2].start, 4, accuracy: 0.0001)
        XCTAssertEqual(segments[2].end, 6, accuracy: 0.0001)
        XCTAssertNotEqual(segments[2].id, "take")
        XCTAssertEqual(Timeline.editedDuration(segments), 6, accuracy: 0.0001)
    }

    func testBoundaryRangesRetainTheOriginalIDOnTheLeadingPiece() async throws {
        let leadingTarget = root.appendingPathComponent("leading-target.qreataproj")
        let leadingSource = root.appendingPathComponent("leading-source.qreataproj")
        try makeProject(at: leadingTarget, duration: 4, name: "old-leading", cursorTime: 1)
        try makeProject(at: leadingSource, duration: 2, name: "new-leading", cursorTime: 0)

        let leading = try await ProjectTakeReplacer().replaceDetails(
            sourceProjectURL: leadingSource, to: leadingTarget,
            replacingSessionRange: TimeRange(start: 0, end: 2))
        let leadingSegments = try store.loadEditState(from: leadingTarget).segments
        XCTAssertEqual(leading.replacedSegmentID, "s1")
        XCTAssertEqual(leadingSegments[0], EditSegment(id: "s1", start: 4, end: 6))
        XCTAssertEqual(leadingSegments[1].start, 2, accuracy: 0.0001)
        XCTAssertEqual(leadingSegments[1].end, 4, accuracy: 0.0001)
        XCTAssertNotEqual(leadingSegments[1].id, "s1")

        let trailingTarget = root.appendingPathComponent("trailing-target.qreataproj")
        let trailingSource = root.appendingPathComponent("trailing-source.qreataproj")
        try makeProject(at: trailingTarget, duration: 4, name: "old-trailing", cursorTime: 1)
        try makeProject(at: trailingSource, duration: 2, name: "new-trailing", cursorTime: 0)

        let trailing = try await ProjectTakeReplacer().replaceDetails(
            sourceProjectURL: trailingSource, to: trailingTarget,
            replacingSessionRange: TimeRange(start: 2, end: 4))
        let trailingSegments = try store.loadEditState(from: trailingTarget).segments
        XCTAssertEqual(trailingSegments[0], EditSegment(id: "s1", start: 0, end: 2))
        XCTAssertEqual(trailingSegments[1].id, trailing.replacedSegmentID)
        XCTAssertTrue(trailingSegments[1].id.hasPrefix("replace-"))
        XCTAssertEqual(trailingSegments[1].start, 4, accuracy: 0.0001)
        XCTAssertEqual(trailingSegments[1].end, 6, accuracy: 0.0001)
    }

    func testShortReplacementIsRejectedWithoutChangingEitherProject() async throws {
        let target = root.appendingPathComponent("target.qreataproj")
        let source = root.appendingPathComponent("source.qreataproj")
        try makeProject(at: target, duration: 4, name: "old", cursorTime: 1)
        try makeProject(at: source, duration: 1, name: "new", cursorTime: 0)
        let manifest = try store.loadManifest(from: target)
        let state = try store.loadEditState(from: target)

        do {
            _ = try await ProjectTakeReplacer().replaceDetails(
                sourceProjectURL: source, to: target, replacingSessionRange: TimeRange(start: 1, end: 3))
            XCTFail("expected short-take rejection")
        } catch let error as ProjectTakeReplaceError {
            XCTAssertEqual(error, .replacementTakeTooShort)
        }
        XCTAssertEqual(try store.loadManifest(from: target), manifest)
        XCTAssertEqual(try store.loadEditState(from: target), state)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testMissingSegmentDoesNotImportSource() async throws {
        let target = root.appendingPathComponent("target.qreataproj")
        let source = root.appendingPathComponent("source.qreataproj")
        try makeProject(at: target, duration: 2, name: "old", cursorTime: 1)
        try makeProject(at: source, duration: 1, name: "new", cursorTime: 0)

        do {
            _ = try await ProjectTakeReplacer().replaceDetails(
                sourceProjectURL: source, to: target, replacingSegmentID: "gone")
            XCTFail("expected missing segment")
        } catch let error as ProjectTakeReplaceError {
            XCTAssertEqual(error, .replacementSegmentMissing("gone"))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(try store.loadManifest(from: target).durationSeconds, 2, accuracy: 0.0001)
    }

    private func makeProject(at url: URL, duration: Double, name: String, cursorTime: Double) throws {
        let roles: [MediaTrackRole] = [.screen, .camera, .microphone, .systemAudio]
        let tracks = roles.map { role -> MediaTrackDescriptor in
            let file = "\(role.rawValue)-\(name).bin"
            let chunk = MediaChunkDescriptor(relativePath: file, sequence: 0, sessionStart: 0,
                                             sessionEnd: duration, mediaDuration: duration, state: .sealed)
            return MediaTrackDescriptor(role: role, chunks: [chunk])
        }
        var manifest = ProjectManifest.standard(duration: duration, width: 100, height: 100, fps: 30,
                                                hasCamera: true, hasMic: true, hasCursor: true, now: name)
        manifest.mediaTracks = tracks
        try store.create(at: url, manifest: manifest)
        for track in tracks {
            try Data("placeholder".utf8).write(to: url.appendingPathComponent(track.chunks[0].relativePath))
        }
        try store.saveCursorTimeline(CursorTimeline(events: [
            CursorEvent(t: cursorTime, x: 0.5, y: 0.5, type: .down)
        ]), to: url)
    }
}
