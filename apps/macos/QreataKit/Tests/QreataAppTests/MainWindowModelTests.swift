import XCTest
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
