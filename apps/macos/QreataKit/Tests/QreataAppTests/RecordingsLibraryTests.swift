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

    /// A fresh temp directory independent of `dir`/`setUpWithError`, for tests that want
    /// full control over which project files exist without inheriting anything from
    /// another test run.
    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("qreata-recordings-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Like `makeProject(name:duration:)`, but lets the caller set `displayName` on the
    /// manifest and pick the destination directory explicitly (`in:`) — used by the
    /// rename/display-name tests below, which each work against their own temp directory.
    private func makeProject(in directory: URL, named name: String, duration: Double = 12,
                             displayName: String?) throws -> URL {
        let url = directory.appendingPathComponent("\(name).qreataproj")
        var manifest = ProjectManifest.standard(duration: duration, width: 1920, height: 1080, fps: 30,
                                                 hasCamera: true, hasMic: true, hasCursor: false,
                                                 now: "2026-08-10T12:00:00.000Z")
        manifest.displayName = displayName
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

    func testDeletePermanentlyRemovesProject() throws {
        let project = try makeProject(name: "20260810-120000")

        try RecordingsLibrary.deletePermanently(project)

        XCTAssertFalse(FileManager.default.fileExists(atPath: project.path))
    }

    func testDeletePermanentlyRejectsNonProjectPath() throws {
        let notes = dir.appendingPathComponent("notes.txt")
        try "hello".write(to: notes, atomically: true, encoding: .utf8)

        XCTAssertThrowsError(try RecordingsLibrary.deletePermanently(notes))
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

    func test_uuidSuffixedProjectNameStillUsesTimestampForTitle() throws {
        _ = try makeProject(name: "20260812-140300-a1b2c3d4")

        let entry = try XCTUnwrap(RecordingsLibrary.entries(in: dir).first)

        XCTAssertTrue(entry.title.contains("12"))
        XCTAssertTrue(entry.title.contains("14:03"))
    }

    func testFormattedTitleUsesEnglishMonthAndHourCycle() throws {
        let date = try XCTUnwrap(Calendar(identifier: .gregorian).date(from: DateComponents(
            timeZone: TimeZone(secondsFromGMT: 0), year: 2026, month: 9, day: 4, hour: 23, minute: 36
        )))

        let title = RecordingsLibrary.formattedTitle(
            for: date,
            locale: Locale(identifier: "en_US"),
            timeZone: try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        )

        XCTAssertEqual(title, "Sep 4, 11:36\u{202F}PM")
        XCTAssertFalse(title.contains("сент"))
    }

    func testFormattedTitleUsesRussianMonthAndHourCycle() throws {
        let date = try XCTUnwrap(Calendar(identifier: .gregorian).date(from: DateComponents(
            timeZone: TimeZone(secondsFromGMT: 0), year: 2026, month: 9, day: 4, hour: 23, minute: 36
        )))

        let title = RecordingsLibrary.formattedTitle(
            for: date,
            locale: Locale(identifier: "ru_RU"),
            timeZone: try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        )

        XCTAssertEqual(title, "4 сент., 23:36")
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

    func testEntryPrefersDisplayNameFromManifest() throws {
        let dir = try makeTempDirectory()
        let project = try makeProject(in: dir, named: "20260818-100000", duration: 12,
                                      displayName: "Демо фичи")
        let entries = RecordingsLibrary.allEntries(in: dir)
        XCTAssertEqual(entries.first?.title, "Демо фичи")
        XCTAssertEqual(entries.first?.url, project)
    }

    func testEntryFallsBackToDateTitleWithoutDisplayName() throws {
        let dir = try makeTempDirectory()
        _ = try makeProject(in: dir, named: "20260818-100000", duration: 12, displayName: nil)
        let entries = RecordingsLibrary.allEntries(in: dir)
        XCTAssertEqual(entries.first?.title, entries.first?.dateText)
    }

    func testRenameWritesDisplayNameIntoManifest() throws {
        let dir = try makeTempDirectory()
        let project = try makeProject(in: dir, named: "20260818-100000", duration: 12, displayName: nil)
        try RecordingsLibrary.rename(project, to: "  Новое имя  ")
        XCTAssertEqual(RecordingsLibrary.allEntries(in: dir).first?.title, "Новое имя")
    }

    func testRenameToBlankIsRejected() throws {
        let dir = try makeTempDirectory()
        let project = try makeProject(in: dir, named: "20260818-100000", duration: 12, displayName: nil)
        XCTAssertThrowsError(try RecordingsLibrary.rename(project, to: "   "))
    }

    func testEntryReportsPackageFileSize() throws {
        let dir = try makeTempDirectory()
        let project = try makeProject(in: dir, named: "20260818-100000", duration: 12, displayName: nil)
        try Data(repeating: 0, count: 2048)
            .write(to: project.appendingPathComponent("screen.mp4"))
        let entries = RecordingsLibrary.allEntries(in: dir)
        XCTAssertNotNil(entries.first?.fileSizeBytes)
        XCTAssertGreaterThanOrEqual(entries.first?.fileSizeBytes ?? 0, 2048)
    }

    func testEntrySizeIncludesNestedProjectAssets() throws {
        let project = try makeProject(in: dir, named: "20260818-100002", duration: 12, displayName: nil)
        let assets = project.appendingPathComponent("assets/backgrounds", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 4096).write(to: assets.appendingPathComponent("photo.png"))

        let entry = try XCTUnwrap(RecordingsLibrary.allEntries(in: dir).first)

        XCTAssertGreaterThanOrEqual(entry.fileSizeBytes ?? 0, 4096)
    }

    func testFormattedFileSize() {
        XCTAssertEqual(RecordingsLibrary.formattedFileSize(0), "0 КБ")
        XCTAssertEqual(RecordingsLibrary.formattedFileSize(1_500_000), "1,5 МБ")
        XCTAssertEqual(RecordingsLibrary.formattedFileSize(2_400_000_000), "2,4 ГБ")
    }

    func testEntryReportsRecoveredJournalState() throws {
        let project = dir.appendingPathComponent("20260818-100000.qreataproj")
        var journal = RecordingJournal.initial(dimensions: Dimensions(width: 1920, height: 1080),
                                               fps: 30, hasCamera: false, hasMic: false, now: "now")
        journal.lifecycle = .recovered
        try store.beginRecording(at: project, journal: journal)
        try store.saveManifest(ProjectManifest.standard(duration: 2, width: 1920, height: 1080, fps: 30,
                                                        hasCamera: false, hasMic: false, hasCursor: true,
                                                        now: "now"), to: project)

        let entry = try XCTUnwrap(RecordingsLibrary.allEntries(in: dir).first)
        XCTAssertEqual(entry.recoveryState, .recovered)
        XCTAssertEqual(entry.recoveryBadge, "Восстановлено")
    }

    func testEntryReportsCorruptJournalAsInterrupted() throws {
        let project = dir.appendingPathComponent("20260818-100001.qreataproj")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try Data("{bad json".utf8).write(to: project.appendingPathComponent("recording.json"))

        let entry = try XCTUnwrap(RecordingsLibrary.allEntries(in: dir).first)
        XCTAssertEqual(entry.recoveryState, .interrupted)
        XCTAssertEqual(entry.recoveryBadge, "Прервано")
    }
}
