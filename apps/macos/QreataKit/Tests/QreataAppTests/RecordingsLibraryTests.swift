import EditModel
import Recorder
import XCTest
@testable import QreataApp

final class RecordingsLibraryTests: XCTestCase {
    var dir: URL!
    let store = ProjectStore()

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qreata-recordings-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func makeProject(name: String, duration: Double = 12) throws -> URL {
        let url = dir.appendingPathComponent("\(name).qreataproj")
        let manifest = ProjectManifest.standard(duration: duration, width: 1920, height: 1080, fps: 30,
                                                 hasCamera: true, hasMic: true, hasCursor: false,
                                                 now: "2026-08-10T12:00:00.000Z")
        try store.create(at: url, manifest: manifest)
        return url
    }

    func test_emptyDirectory_returnsEmpty() {
        XCTAssertEqual(RecordingsLibrary.entries(in: dir), [])
    }

    func test_missingDirectory_returnsEmpty() {
        let missing = dir.appendingPathComponent("does-not-exist")
        XCTAssertEqual(RecordingsLibrary.entries(in: missing), [])
    }

    func test_skipsNonQreataprojItems() throws {
        _ = try makeProject(name: "20260810-120000")
        try "hello".write(to: dir.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("SomeOtherFolder"),
                                                  withIntermediateDirectories: true)

        let entries = RecordingsLibrary.entries(in: dir)

        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].url.lastPathComponent, "20260810-120000.qreataproj")
    }

    func test_sortsNewestFirst_byEncodedFolderTimestamp() throws {
        _ = try makeProject(name: "20260101-090000")
        _ = try makeProject(name: "20260812-140300")
        _ = try makeProject(name: "20260601-120000")

        let entries = RecordingsLibrary.entries(in: dir)

        // Compared by name, not full `URL` equality — `contentsOfDirectory` resolves
        // symlinks in the path it returns (`/var` -> `/private/var` on macOS) and adds a
        // trailing slash for directories, neither of which matters for "is this the same
        // recording, in the right order" but both of which would make a raw `URL`
        // equality check fragile.
        XCTAssertEqual(entries.map { $0.url.deletingPathExtension().lastPathComponent },
                        ["20260812-140300", "20260601-120000", "20260101-090000"])
    }

    func test_limitsToEightMostRecent() throws {
        for i in 0..<12 {
            let stamp = String(format: "202601%02d-120000", i + 1)
            _ = try makeProject(name: stamp)
        }

        let entries = RecordingsLibrary.entries(in: dir)

        XCTAssertEqual(entries.count, RecordingsLibrary.displayLimit)
        // Newest of the 12 (day 12) must be first.
        XCTAssertEqual(entries.first?.url.deletingPathExtension().lastPathComponent, "20260112-120000")
    }

    func test_allEntries_returnsEveryProjectNewestFirst() throws {
        for i in 0..<12 {
            let stamp = String(format: "202601%02d-120000", i + 1)
            _ = try makeProject(name: stamp)
        }

        let entries = RecordingsLibrary.allEntries(in: dir)

        XCTAssertEqual(entries.count, 12)
        XCTAssertEqual(entries.first?.url.deletingPathExtension().lastPathComponent, "20260112-120000")
        XCTAssertEqual(entries.last?.url.deletingPathExtension().lastPathComponent, "20260101-120000")
    }

    func test_moveToTrash_rejectsNonProjectPath() throws {
        let notes = dir.appendingPathComponent("notes.txt")
        try "hello".write(to: notes, atomically: true, encoding: .utf8)

        XCTAssertThrowsError(try RecordingsLibrary.moveToTrash(notes))
        XCTAssertTrue(FileManager.default.fileExists(atPath: notes.path))
    }

    func test_readsDurationFromManifest() throws {
        _ = try makeProject(name: "20260810-140300", duration: 125)

        let entries = RecordingsLibrary.entries(in: dir)

        XCTAssertEqual(entries.first?.url.deletingPathExtension().lastPathComponent, "20260810-140300")
        XCTAssertEqual(entries.first?.duration, 125)
    }

    func test_missingManifest_durationIsNil() throws {
        let url = dir.appendingPathComponent("20260810-140300.qreataproj")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

        let entries = RecordingsLibrary.entries(in: dir)

        XCTAssertEqual(entries.first?.duration, nil)
    }

    func test_titleDerivedFromFolderTimestamp() throws {
        _ = try makeProject(name: "20260812-140300")

        let entries = RecordingsLibrary.entries(in: dir)

        // "12 авг, 14:03" — day, abbreviated Russian month, comma, HH:mm.
        XCTAssertTrue(entries.first?.title.contains("12") ?? false)
        XCTAssertTrue(entries.first?.title.contains("14:03") ?? false)
    }

    func test_nonEncodedFolderName_fallsBackToFilesystemDate_andStillListed() throws {
        let url = dir.appendingPathComponent("MyRecording.qreataproj")
        let manifest = ProjectManifest.standard(duration: 5, width: 1920, height: 1080, fps: 30,
                                                 hasCamera: false, hasMic: false, hasCursor: false,
                                                 now: "2026-08-10T12:00:00.000Z")
        try store.create(at: url, manifest: manifest)

        let entries = RecordingsLibrary.entries(in: dir)

        XCTAssertEqual(entries.count, 1)
        XCTAssertFalse(entries[0].title.isEmpty)
    }

    func test_formattedDuration_undersMinute() {
        XCTAssertEqual(RecordingsLibrary.formattedDuration(45), "0:45")
    }

    func test_formattedDuration_minutesAndSeconds() {
        XCTAssertEqual(RecordingsLibrary.formattedDuration(125), "2:05")
    }

    func test_formattedDuration_hours() {
        XCTAssertEqual(RecordingsLibrary.formattedDuration(3725), "1:02:05")
    }
}
