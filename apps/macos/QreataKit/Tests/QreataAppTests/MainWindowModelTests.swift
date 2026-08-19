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
}
