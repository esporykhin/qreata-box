import EditModel
import Foundation
import Transcription
import XCTest
@testable import QreataApp

@MainActor
final class SubtitleExportViewModelTests: XCTestCase {
    private let state = EditState.initial(duration: 5, now: "now")
    private var transcript: Transcript {
        Transcript(locale: "ru", segments: [TranscriptSegment(start: 1, end: 2, text: "Привет 👩‍💻")],
                   createdAt: "now", timebase: MicTimebase.sessionMarker)
    }

    func testCancelledSaveDoesNotWriteAndClearsPreviousMessage() {
        var writes = 0
        var names: [String] = []
        let vm = SubtitleExportViewModel(savePanel: { names.append($0); return nil },
                                         write: { _, _ in writes += 1 })
        vm.start(transcript: nil, state: state, suggestedName: "Lesson")
        guard case .failed = vm.phase else { return XCTFail("Missing transcript should fail") }
        vm.start(transcript: transcript, state: state, suggestedName: "Lesson")
        XCTAssertEqual(vm.phase, .idle)
        XCTAssertEqual(names, ["Lesson"])
        XCTAssertEqual(writes, 0)
    }

    func testInvalidOrMissingTranscriptNeverOpensSavePanel() {
        var panels = 0
        let vm = SubtitleExportViewModel(savePanel: { _ in panels += 1; return nil })
        vm.start(transcript: nil, state: state, suggestedName: "Lesson")
        guard case .failed(let message) = vm.phase else { return XCTFail("Expected failure") }
        XCTAssertFalse(message.isEmpty)
        XCTAssertNotEqual(message, "subtitles.missingTranscript")
        var edited = state
        edited.trackMediaEdits = [TrackMediaEdit(role: .microphone, range: TimeRange(start: 1, end: 2))]
        vm.start(transcript: transcript, state: edited, suggestedName: "Lesson")
        guard case .failed = vm.phase else { return XCTFail("Stale transcript should fail") }
        XCTAssertEqual(panels, 0)
    }

    func testWritesRealUTF8FileAndReportsSavedDestination() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Lesson.srt")
        let vm = SubtitleExportViewModel(savePanel: { _ in file })
        vm.start(transcript: transcript, state: state, suggestedName: "Lesson")
        XCTAssertEqual(vm.phase, .saved(file))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8),
                       "1\n00:00:01,000 --> 00:00:02,000\nПривет 👩‍💻\n\n")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["Lesson.srt"])
    }

    func testWriteFailureIsVisibleAndCanBeRetried() {
        let file = URL(fileURLWithPath: "/tmp/Lesson.srt")
        var shouldFail = true
        let vm = SubtitleExportViewModel(savePanel: { _ in file }, write: { _, _ in
            if shouldFail { throw CocoaError(.fileWriteOutOfSpace) }
        })
        vm.start(transcript: transcript, state: state, suggestedName: "Lesson")
        guard case .failed(let message) = vm.phase else { return XCTFail("Expected IO failure") }
        XCTAssertTrue(message.contains(CocoaError(.fileWriteOutOfSpace).localizedDescription))
        shouldFail = false
        vm.start(transcript: transcript, state: state, suggestedName: "Lesson")
        XCTAssertEqual(vm.phase, .saved(file))
    }

    func testRemoteDestinationIsRejectedBeforeWriter() {
        var writes = 0
        let vm = SubtitleExportViewModel(savePanel: { _ in URL(string: "https://example.test/lesson.srt") },
                                         write: { _, _ in writes += 1 })
        vm.start(transcript: transcript, state: state, suggestedName: "Lesson")
        guard case .failed = vm.phase else { return XCTFail("Expected local-only failure") }
        XCTAssertEqual(writes, 0)
    }
}
