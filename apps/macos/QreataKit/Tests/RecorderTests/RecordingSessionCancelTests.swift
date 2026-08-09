import XCTest
@testable import Recorder

final class RecordingSessionCancelTests: XCTestCase {
    var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qreata-cancel-\(UUID().uuidString)/Rec.qreataproj")
    }
    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir.deletingLastPathComponent())
    }

    func testCancelStopsTracksAndRemovesDirectory() async throws {
        let screen = FakeRecorder()
        var clock: [Double] = [100]
        let s = RecordingSession(
            store: ProjectStore(),
            tracks: RecordingTracks(screen: screen),
            configuration: RecordingConfiguration(),
            clock: { clock.isEmpty ? 0 : clock.removeFirst() }, now: { "t" })
        try await s.start(projectURL: dir, dimensions: Dimensions(width: 10, height: 10))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path))
        await s.cancel()
        XCTAssertTrue(screen.stopped)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
        XCTAssertEqual(s.elapsed(), 0)
        do { _ = try await s.stop(); XCTFail("expected throw") }
        catch { XCTAssertEqual(error as? RecordingError, .writerFailed("not started")) }
    }

    func testCaptureDeviceEquatable() {
        XCTAssertEqual(CaptureDevice(id: "a", name: "Cam"), CaptureDevice(id: "a", name: "Cam"))
    }
}
