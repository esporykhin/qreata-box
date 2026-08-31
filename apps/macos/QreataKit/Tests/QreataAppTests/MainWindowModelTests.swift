import AVFoundation
import EditModel
import XCTest
import Recorder
@testable import QreataApp

@MainActor
final class MainWindowModelTests: XCTestCase {
    func testInitialScreenIsLibrary() {
        let model = MainWindowModel()
        XCTAssertEqual(model.screen, .library)
    }

    func testGoSwitchesScreen() {
        let model = MainWindowModel()
        model.go(to: .record)
        XCTAssertEqual(model.screen, .record)
    }

    func testLeavingEditorRunsTeardownExactlyOnce() {
        let model = MainWindowModel()
        var teardownCount = 0
        model.go(to: .editor(URL(fileURLWithPath: "/tmp/a.qreataproj")))
        model.editorTeardown = { teardownCount += 1 }
        model.go(to: .library)
        XCTAssertEqual(teardownCount, 1)
    }

    func testTeardownDoesNotRunWhenEntering() {
        let model = MainWindowModel()
        var teardownCount = 0
        model.editorTeardown = { teardownCount += 1 }
        model.go(to: .editor(URL(fileURLWithPath: "/tmp/a.qreataproj")))
        XCTAssertEqual(teardownCount, 0)
    }

    func testLeavingRecordRunsRecordTeardown() {
        let model = MainWindowModel()
        var teardownCount = 0
        model.go(to: .record)
        model.recordTeardown = { teardownCount += 1 }
        model.go(to: .library)
        XCTAssertEqual(teardownCount, 1)
    }

    func testGoingToSameScreenDoesNotRunTeardown() {
        let model = MainWindowModel()
        var teardownCount = 0
        model.go(to: .record)
        model.recordTeardown = { teardownCount += 1 }
        model.go(to: .record)
        XCTAssertEqual(teardownCount, 0)
    }

    func testEditorTeardownRunsWhenJumpingDirectlyToRecord() {
        let model = MainWindowModel()
        var teardownCount = 0
        model.go(to: .editor(URL(fileURLWithPath: "/tmp/a.qreataproj")))
        model.editorTeardown = { teardownCount += 1 }
        model.go(to: .record)
        XCTAssertEqual(teardownCount, 1)
    }

    func testStartAddingClipPreservesTargetBeforeLeavingEditor() {
        let model = MainWindowModel()
        let target = URL(fileURLWithPath: "/tmp/original.qreataproj")
        let recorder = RecorderViewModel(sessionFactory: { _ in NavigationSessionHandle() })
        model.go(to: .editor(target))

        model.startAddingClip(to: target, recorder: recorder)

        XCTAssertEqual(model.screen, .record)
        XCTAssertEqual(recorder.appendTargetProjectURL, target)
    }

    func testStartReplacingTakePreservesTargetAndRangeBeforeLeavingEditor() {
        let model = MainWindowModel()
        let target = URL(fileURLWithPath: "/tmp/original.qreataproj")
        let recorder = RecorderViewModel(sessionFactory: { _ in NavigationSessionHandle() })
        model.go(to: .editor(target))
        let range = TimeRange(start: 2, end: 4)

        model.startReplacingTake(in: target, sourceRange: range, recorder: recorder)

        XCTAssertEqual(model.screen, .record)
        XCTAssertEqual(recorder.replaceTakePreparation,
                       RecorderViewModel.ReplaceTakePreparation(projectURL: target, sourceRange: range))
    }

    func testStartReplacingTakeRejectsInvalidRangeAndStaysInEditor() {
        let model = MainWindowModel()
        let target = URL(fileURLWithPath: "/tmp/original.qreataproj")
        let recorder = RecorderViewModel(sessionFactory: { _ in NavigationSessionHandle() })
        model.go(to: .editor(target))

        model.startReplacingTake(in: target, sourceRange: TimeRange(start: 3, end: 3.25), recorder: recorder)

        XCTAssertEqual(model.screen, .editor(target))
        XCTAssertNil(recorder.replaceTakePreparation)
    }

    // MARK: - Sidebar screens (.settings/.accounts/.about)

    func testNavigatingToSettingsAccountsAboutSwitchesScreen() {
        let model = MainWindowModel()
        model.go(to: .settings)
        XCTAssertEqual(model.screen, .settings)
        model.go(to: .accounts)
        XCTAssertEqual(model.screen, .accounts)
        model.go(to: .about)
        XCTAssertEqual(model.screen, .about)
    }

    func testNavigatingBetweenSidebarScreensRunsNoTeardown() {
        let model = MainWindowModel()
        var editorTeardownCount = 0
        var recordTeardownCount = 0
        model.editorTeardown = { editorTeardownCount += 1 }
        model.recordTeardown = { recordTeardownCount += 1 }

        model.go(to: .settings)
        model.go(to: .accounts)
        model.go(to: .about)
        model.go(to: .library)

        XCTAssertEqual(editorTeardownCount, 0)
        XCTAssertEqual(recordTeardownCount, 0)
    }

    func testLeavingEditorForSettingsRunsEditorTeardown() {
        let model = MainWindowModel()
        var teardownCount = 0
        model.go(to: .editor(URL(fileURLWithPath: "/tmp/a.qreataproj")))
        model.editorTeardown = { teardownCount += 1 }
        model.go(to: .settings)
        XCTAssertEqual(teardownCount, 1)
    }

    func testOpenSettingsNavigatesToSettingsScreen() {
        let model = MainWindowModel()
        model.openSettings()
        XCTAssertEqual(model.screen, .settings)
    }

    func testOpenSettingsAccountsTabNavigatesToAccountsScreen() {
        let model = MainWindowModel()
        model.openSettingsAccountsTab()
        XCTAssertEqual(model.screen, .accounts)
    }
}

@MainActor
private final class NavigationSessionHandle: SessionHandle {
    func start(projectURL: URL, dimensions: Dimensions) async throws {}
    func stop() async throws -> URL { URL(fileURLWithPath: "/tmp/new.qreataproj") }
    func cancel() async {}
    func elapsed() -> Double { 0 }
    func feedCursorMove(t: Double, x: Double, y: Double) {}
    func feedCursorClick(t: Double, x: Double, y: Double, down: Bool) {}
    func pause() async {}
    func resume() async {}
    var isPaused: Bool { false }
    var cameraPreviewSession: AVCaptureSession? { nil }
}
