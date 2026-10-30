import XCTest
import EditModel
import Recorder
import RenderEngine
@testable import QreataApp

@MainActor
private final class FakeExporting: Exporting {
    var progressValues: [Double] = []
    var error: Error?
    /// When set, `export` awaits this instead of returning right after emitting progress
    /// — lets tests call `cancel()` on the view model while the export is still "running"
    /// and observe the resulting `CancellationError` unwind.
    var suspendForever = false
    private(set) var capturedRequest: ExportRequest?

    nonisolated func export(_ request: ExportRequest, progress: @escaping (Double) -> Void) async throws {
        await MainActor.run { self.capturedRequest = request }
        for value in await progressValues {
            try Task.checkCancellation()
            progress(value)
            await Task.yield()
        }
        if await suspendForever {
            // Sleeps effectively forever; only resolves early via cancellation, which
            // surfaces here as `CancellationError`.
            try await Task.sleep(nanoseconds: 3_600_000_000_000)
        }
        try Task.checkCancellation()
        if let error = await error { throw error }
    }
}

private struct DummyError: LocalizedError {
    var errorDescription: String? { "диск переполнен" }
}

@MainActor
final class ExportViewModelTests: XCTestCase {
    var dir: URL!
    let store = ProjectStore()

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qreata-export-test-\(UUID().uuidString)/Rec.qreataproj")
        try store.create(at: dir, manifest: ProjectManifest.standard(
            duration: 10, width: 1920, height: 1080, fps: 30,
            hasCamera: false, hasMic: false, hasCursor: false,
            now: "2026-08-10T10:00:00.000Z"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir.deletingLastPathComponent())
    }

    func makeEditor() throws -> EditorViewModel {
        try EditorViewModel(projectURL: dir, store: store)
    }

    // MARK: - Happy path

    func testHappyPathTracksProgressThenDone() async throws {
        let editor = try makeEditor()
        let fake = FakeExporting()
        fake.progressValues = [0.3, 0.9]
        let outputURL = URL(fileURLWithPath: "/tmp/out.mp4")
        var completions = 0
        let vm = ExportViewModel(editor: editor, exporter: fake, savePanelProvider: { outputURL }, onCompleted: { completions += 1 })

        var observedPhases: [ExportViewModel.Phase] = []
        let cancellable = vm.$phase.sink { observedPhases.append($0) }

        await vm.start()
        cancellable.cancel()

        XCTAssertEqual(vm.phase, .done(outputURL))
        XCTAssertEqual(completions, 1)
        XCTAssertTrue(observedPhases.contains(.exporting(progress: 0.3)))
        XCTAssertTrue(observedPhases.contains(.exporting(progress: 0.9)))
        XCTAssertEqual(observedPhases.last, .done(outputURL))
        XCTAssertEqual(fake.capturedRequest?.outputURL, outputURL)
    }

    // MARK: - Failure

    func testFailureSetsFailedWithRussianMessage() async throws {
        let editor = try makeEditor()
        let fake = FakeExporting()
        fake.error = DummyError()
        var completions = 0
        let vm = ExportViewModel(editor: editor, exporter: fake,
                                  savePanelProvider: { URL(fileURLWithPath: "/tmp/out.mp4") }, onCompleted: { completions += 1 })

        await vm.start()

        guard case .failed(let message) = vm.phase else {
            return XCTFail("expected .failed, got \(vm.phase)")
        }
        XCTAssertEqual(message, "Ошибка экспорта: диск переполнен")
        XCTAssertEqual(completions, 0)
    }

    // MARK: - Cancelled save panel

    func testNilSavePanelStaysIdle() async throws {
        let editor = try makeEditor()
        let fake = FakeExporting()
        let vm = ExportViewModel(editor: editor, exporter: fake, savePanelProvider: { nil })

        await vm.start()

        XCTAssertEqual(vm.phase, .idle)
        XCTAssertNil(fake.capturedRequest)
    }

    // MARK: - Cancel mid-export

    func testCancelMidExportReturnsToIdle() async throws {
        let editor = try makeEditor()
        let fake = FakeExporting()
        fake.suspendForever = true
        var completions = 0
        let vm = ExportViewModel(editor: editor, exporter: fake,
                                  savePanelProvider: { URL(fileURLWithPath: "/tmp/out.mp4") }, onCompleted: { completions += 1 })

        let startTask = Task { await vm.start() }

        // Wait until the export has actually begun (phase moved off `.idle`) before
        // cancelling, so this exercises a genuine mid-export cancel rather than racing
        // the save-panel/save step.
        while vm.phase == .idle {
            await Task.yield()
        }
        vm.cancel()
        await startTask.value

        XCTAssertEqual(vm.phase, .idle)
        XCTAssertEqual(completions, 0)
    }

    // MARK: - Saves pending edits first

    func testStartSavesPendingEditsBeforeExporting() async throws {
        let editor = try makeEditor()
        editor.setPadding(42)
        XCTAssertTrue(editor.isDirty)
        let fake = FakeExporting()
        var completions = 0
        let vm = ExportViewModel(editor: editor, exporter: fake,
                                  savePanelProvider: { URL(fileURLWithPath: "/tmp/out.mp4") }, onCompleted: { completions += 1 })

        await vm.start()

        XCTAssertFalse(editor.isDirty)
        XCTAssertEqual(completions, 1)
        XCTAssertEqual(fake.capturedRequest?.state.videoPadding, 42)
    }

    // MARK: - Save failure is non-fatal

    func testStartLogsButIgnoresSaveFailure() async throws {
        let editor = try makeEditor()
        editor.setPadding(42)
        XCTAssertTrue(editor.isDirty)
        // Remove the project directory out from under `saveIfNeeded()` so it throws —
        // export should still proceed rather than getting stuck.
        try FileManager.default.removeItem(at: dir)
        let fake = FakeExporting()
        let outputURL = URL(fileURLWithPath: "/tmp/out.mp4")
        let vm = ExportViewModel(editor: editor, exporter: fake, savePanelProvider: { outputURL })

        await vm.start()

        XCTAssertEqual(vm.phase, .done(outputURL))
        XCTAssertNotNil(fake.capturedRequest)
    }

    // MARK: - Dismiss

    func testDismissReturnsToIdle() async throws {
        let editor = try makeEditor()
        let fake = FakeExporting()
        fake.error = DummyError()
        var completions = 0
        let vm = ExportViewModel(editor: editor, exporter: fake,
                                  savePanelProvider: { URL(fileURLWithPath: "/tmp/out.mp4") }, onCompleted: { completions += 1 })

        await vm.start()
        guard case .failed = vm.phase else { return XCTFail("expected .failed, got \(vm.phase)") }

        vm.dismiss()

        XCTAssertEqual(vm.phase, .idle)
        XCTAssertEqual(completions, 0)
    }
}
