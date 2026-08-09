import XCTest
@testable import EditModel

final class EditHistoryTests: XCTestCase {
    func makeState(_ padding: Double) -> EditState {
        var s = EditState.initial(duration: 10, now: "t")
        s.videoPadding = padding
        return s
    }

    func testUndoRedoFlow() {
        var h = EditHistory(initial: makeState(0))
        h.push(makeState(1))
        h.push(makeState(2))
        XCTAssertEqual(h.current.videoPadding, 2)
        XCTAssertEqual(h.undo()?.videoPadding, 1)
        XCTAssertEqual(h.undo()?.videoPadding, 0)
        XCTAssertNil(h.undo())
        XCTAssertEqual(h.redo()?.videoPadding, 1)
    }

    func testPushClearsRedoTail() {
        var h = EditHistory(initial: makeState(0))
        h.push(makeState(1))
        _ = h.undo()
        h.push(makeState(5))
        XCTAssertFalse(h.canRedo)
        XCTAssertEqual(h.current.videoPadding, 5)
    }

    func testDuplicatePushIgnored() {
        var h = EditHistory(initial: makeState(0))
        h.push(makeState(0))
        XCTAssertFalse(h.canUndo)
    }

    func testDepthLimit() {
        var h = EditHistory(initial: makeState(0))
        for i in 1...150 { h.push(makeState(Double(i))) }
        var undos = 0
        while h.undo() != nil { undos += 1 }
        XCTAssertEqual(undos, 100)
    }
}
