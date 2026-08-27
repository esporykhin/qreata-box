import EditModel
import XCTest
@testable import Recorder

final class RecoveryCoordinatorTests: XCTestCase {
    private var root: URL!
    private let store = ProjectStore()

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("qreata-recovery-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeJournal() -> RecordingJournal {
        RecordingJournal.initial(dimensions: Dimensions(width: 1920, height: 1080), fps: 30,
                                 hasCamera: true, hasMic: true, now: "2026-08-27T00:00:00Z")
    }

    private func makeProject(_ name: String = "20260827-000000") -> URL {
        root.appendingPathComponent("\(name).qreataproj")
    }

    private func sealed(_ track: RecordingTrack, _ file: String, _ sequence: Int,
                        _ start: Double, _ end: Double) -> TrackChunk {
        TrackChunk(track: track, file: file, sequence: sequence, lifecycle: .finalized,
                   sessionStartSeconds: start, sessionEndSeconds: end, byteCount: 1)
    }

    func testCrashBeforeFirstSealedChunkIsLeftVisibleAndUnchanged() async throws {
        let project = makeProject()
        try store.beginRecording(at: project, journal: makeJournal())

        let result = await RecoveryCoordinator(durationProbe: { _ in 2 }).scan(in: root)

        XCTAssertTrue(result.recovered.isEmpty)
        XCTAssertTrue(result.diagnostics.contains { $0.kind == .noRecoverableChunks })
        XCTAssertFalse(FileManager.default.fileExists(atPath: project.appendingPathComponent("project.json").path))
        XCTAssertEqual(try store.loadRecordingJournal(from: project).lifecycle, .recording)
    }

    func testRecoversContiguousScreenPrefixAndIgnoresOpenTail() async throws {
        let project = makeProject()
        var journal = makeJournal()
        journal.chunks = [
            sealed(.screen, "screen-000.mp4", 0, 0, 5),
            sealed(.screen, "screen-001.mp4", 1, 5, 10),
            TrackChunk(track: .screen, file: "screen-002.mp4", sequence: 2,
                       lifecycle: .open, sessionStartSeconds: 10, sessionEndSeconds: 15)
        ]
        try store.beginRecording(at: project, journal: journal)
        for file in ["screen-000.mp4", "screen-001.mp4", "screen-002.mp4"] {
            try Data([1]).write(to: project.appendingPathComponent(file))
        }

        let result = await RecoveryCoordinator(durationProbe: { url in
            url.lastPathComponent == "screen-002.mp4" ? 5 : 5
        }).scan(in: root)

        XCTAssertEqual(result.recovered, [project])
        let manifest = try store.loadManifest(from: project)
        XCTAssertEqual(manifest.durationSeconds, 10, accuracy: 0.001)
        XCTAssertEqual(manifest.mediaChunks(for: .screen).count, 2)
        XCTAssertEqual(try store.loadRecordingJournal(from: project).lifecycle, .recovered)
        XCTAssertTrue(FileManager.default.fileExists(atPath: project.appendingPathComponent("screen-002.mp4").path))
    }

    func testMissingSealedChunkDoesNotBlockValidPrefixAndDoesNotAdvertiseMissingCamera() async throws {
        let project = makeProject()
        var journal = makeJournal()
        journal.chunks = [
            sealed(.screen, "screen-000.mp4", 0, 0, 5),
            sealed(.screen, "screen-missing.mp4", 1, 5, 10),
            sealed(.camera, "camera-missing.mp4", 0, 0, 5)
        ]
        try store.beginRecording(at: project, journal: journal)
        try Data([1]).write(to: project.appendingPathComponent("screen-000.mp4"))

        let result = await RecoveryCoordinator(durationProbe: { url in
            url.lastPathComponent == "screen-000.mp4" ? 5 : nil
        }).scan(in: root)

        XCTAssertEqual(result.recovered, [project])
        let manifest = try store.loadManifest(from: project)
        XCTAssertEqual(manifest.durationSeconds, 5, accuracy: 0.001)
        XCTAssertNil(manifest.cameraFile)
        XCTAssertTrue(result.diagnostics.contains { $0.kind == .invalidChunk })
    }

    func testRescanIsIdempotentAndKeepsRecoveredArtifacts() async throws {
        let project = makeProject()
        var journal = makeJournal()
        journal.chunks = [sealed(.screen, "screen-000.mp4", 0, 0, 2)]
        try store.beginRecording(at: project, journal: journal)
        try Data([1]).write(to: project.appendingPathComponent("screen-000.mp4"))
        let coordinator = RecoveryCoordinator(durationProbe: { _ in 2 }, now: { "recovered" })

        let first = await coordinator.scan(in: root)
        let second = await coordinator.scan(in: root)

        XCTAssertEqual(first.recovered, [project])
        XCTAssertTrue(second.recovered.isEmpty)
        XCTAssertEqual(try store.loadManifest(from: project).durationSeconds, 2, accuracy: 0.001)
        XCTAssertTrue(FileManager.default.fileExists(atPath: project.appendingPathComponent("screen-000.mp4").path))
    }

    func testEarlyScreenAnchorIsMappedBeforeSessionZero() async throws {
        let project = makeProject("20260827-000001")
        var journal = makeJournal()
        journal.sessionStartHostTime = 100
        journal.screenStartHostTime = 98
        journal.chunks = [sealed(.screen, "screen-early.mp4", 0, 0, 5)]
        try store.beginRecording(at: project, journal: journal)
        try Data([1]).write(to: project.appendingPathComponent("screen-early.mp4"))

        _ = await RecoveryCoordinator(durationProbe: { _ in 5 }).scan(in: root)

        let manifest = try store.loadManifest(from: project)
        XCTAssertEqual(manifest.durationSeconds, 3, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(manifest.mediaChunks(for: .screen).first).sessionStart, -2, accuracy: 0.001)
    }

    func testLateScreenAnchorKeepsLeadingSessionGap() async throws {
        let project = makeProject("20260827-000002")
        var journal = makeJournal()
        journal.sessionStartHostTime = 100
        journal.screenStartHostTime = 102
        journal.chunks = [sealed(.screen, "screen-late.mp4", 0, 0, 5)]
        try store.beginRecording(at: project, journal: journal)
        try Data([1]).write(to: project.appendingPathComponent("screen-late.mp4"))

        _ = await RecoveryCoordinator(durationProbe: { _ in 5 }).scan(in: root)

        let manifest = try store.loadManifest(from: project)
        XCTAssertEqual(manifest.durationSeconds, 7, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(manifest.mediaChunks(for: .screen).first).sessionStart, 2, accuracy: 0.001)
    }

    func testSystemAudioUsesSameScreenAnchorDuringRecovery() async throws {
        let project = makeProject("20260827-000003")
        var journal = makeJournal()
        journal.sessionStartHostTime = 100
        journal.screenStartHostTime = 102
        journal.chunks = [
            sealed(.screen, "screen-000.mp4", 0, 0, 5),
            sealed(.systemAudio, "system-audio-000.m4a", 0, 0, 5)
        ]
        try store.beginRecording(at: project, journal: journal)
        try Data([1]).write(to: project.appendingPathComponent("screen-000.mp4"))
        try Data([1]).write(to: project.appendingPathComponent("system-audio-000.m4a"))

        _ = await RecoveryCoordinator(durationProbe: { _ in 5 }).scan(in: root)

        let manifest = try store.loadManifest(from: project)
        XCTAssertEqual(try XCTUnwrap(manifest.mediaChunks(for: .screen).first).sessionStart, 2, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(manifest.mediaChunks(for: .systemAudio).first).sessionStart, 2, accuracy: 0.001)
    }
}
