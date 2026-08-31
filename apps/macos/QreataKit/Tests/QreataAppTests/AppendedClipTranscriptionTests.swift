import XCTest
import EditModel
import Recorder
import Transcription
@testable import QreataApp

private struct AppendTranscriptEngine: TranscriptionEngine {
    let result: Result<Transcript, Error>

    func transcribe(audioURL: URL, locale: String,
                    progress: @escaping (Double) -> Void) async throws -> Transcript {
        progress(1)
        return try result.get()
    }
}

private struct AppendTranscriptError: Error {}

final class AppendedClipTranscriptionTests: XCTestCase {
    private var root: URL!
    private let store = ProjectStore()

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("qreata-appended-transcript-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    func testMergePreservesExistingTranscriptAndOffsetsTakeWordsToProjectTime() async throws {
        let project = root.appendingPathComponent("project.qreataproj")
        let take = project.appendingPathComponent("takes/new.qreataproj")
        try makeProject(at: project, duration: 7, micStart: 100, sessionStart: 101)
        try makeProject(at: take, duration: 2, micStart: 200, sessionStart: 201)
        try store.saveTranscript(
            Transcript(locale: "ru-RU", segments: [TranscriptSegment(start: 3, end: 4, text: "старое")],
                       createdAt: "old", timebase: MicTimebase.sessionMarker), to: project
        )
        let recognized = Transcript(locale: "en-US", segments: [
            TranscriptSegment(start: 2, end: 3, text: "new", words: [TranscriptWord(start: 2.2, end: 2.4, text: "new")])
        ], createdAt: "new")
        let updater = AppendedClipTranscription(
            engine: AppendTranscriptEngine(result: .success(recognized)), locale: "en-US",
            materializeMicrophone: { url, _ in url.appendingPathComponent("mic.m4a") }
        )

        let didMerge = try await updater.transcribeAndMerge(
            AppendedProjectClip(projectURL: project, takeProjectURL: take, sessionOffset: 5)
        )

        XCTAssertTrue(didMerge)
        let saved = try store.loadTranscript(from: project)
        XCTAssertEqual(saved.locale, "ru-RU")
        XCTAssertEqual(saved.timebase, MicTimebase.sessionMarker)
        XCTAssertEqual(saved.segments.map(\.text), ["старое", "new"])
        XCTAssertEqual(saved.segments[1].start, 6, accuracy: 0.0001)
        XCTAssertEqual(saved.segments[1].end, 7, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(saved.segments[1].words?.first).start, 6.2, accuracy: 0.0001)
    }

    func testTranscriptionFailureLeavesExistingTranscriptUntouched() async throws {
        let project = root.appendingPathComponent("project.qreataproj")
        let take = project.appendingPathComponent("takes/new.qreataproj")
        try makeProject(at: project, duration: 7, micStart: 100, sessionStart: 100)
        try makeProject(at: take, duration: 2, micStart: 200, sessionStart: 200)
        let original = Transcript(locale: "ru-RU", segments: [TranscriptSegment(start: 1, end: 2, text: "старое")],
                                  createdAt: "old", timebase: MicTimebase.sessionMarker)
        try store.saveTranscript(original, to: project)
        let updater = AppendedClipTranscription(
            engine: AppendTranscriptEngine(result: .failure(AppendTranscriptError())),
            materializeMicrophone: { url, _ in url.appendingPathComponent("mic.m4a") }
        )

        do {
            _ = try await updater.transcribeAndMerge(
                AppendedProjectClip(projectURL: project, takeProjectURL: take, sessionOffset: 5)
            )
            XCTFail("expected transcription failure")
        } catch {}
        XCTAssertEqual(try store.loadTranscript(from: project), original)
    }

    private func makeProject(at url: URL, duration: Double, micStart: Double, sessionStart: Double) throws {
        let manifest = ProjectManifest.standard(duration: duration, width: 100, height: 100, fps: 30,
                                                hasCamera: false, hasMic: true, hasCursor: false, now: "now",
                                                micStartHostTime: micStart, sessionStartHostTime: sessionStart)
        try store.create(at: url, manifest: manifest)
        try Data("audio".utf8).write(to: url.appendingPathComponent("mic.m4a"))
    }
}
