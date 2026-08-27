import XCTest
import EditModel
@testable import Recorder

final class RecordingJournalCoordinatorTests: XCTestCase {
    func testConcurrentSealedChunkReportsCannotOverwriteEachOther() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("qreata-journal-coordinator-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("Take.qreataproj")
        let journal = RecordingJournal.initial(dimensions: Dimensions(width: 100, height: 100), fps: 30,
                                               hasCamera: false, hasMic: false, now: "now")
        let store = ProjectStore()
        try store.beginRecording(at: project, journal: journal)
        let coordinator = RecordingJournalCoordinator(store: store, projectURL: project,
                                                      journal: journal, now: { "now" })

        DispatchQueue.concurrentPerform(iterations: 32) { index in
            let sequence = index + 1
            coordinator.report(TrackChunk(track: .screen, file: "screen-chunk-\(sequence).mp4",
                                          sequence: sequence, lifecycle: .finalized,
                                          sessionStartSeconds: Double(index) * 5,
                                          sessionEndSeconds: Double(sequence) * 5,
                                          byteCount: 42))
        }

        let persisted = try store.loadRecordingJournal(from: project)
        let sealed = persisted.chunks.filter { $0.track == .screen && $0.lifecycle == .finalized }
        XCTAssertEqual(sealed.map(\.sequence).sorted(), Array(1...32))
    }
}
