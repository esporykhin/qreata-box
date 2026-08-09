import XCTest
import EditModel
@testable import Recorder

final class CursorEventAccumulatorTests: XCTestCase {
    func testMoveThrottling() {
        var acc = CursorEventAccumulator(moveSampleInterval: 0.1)
        acc.recordMove(t: 0.00, x: 0.1, y: 0.1)  // первое — записано
        acc.recordMove(t: 0.05, x: 0.2, y: 0.2)  // < 0.1 от последнего — отброшено
        acc.recordMove(t: 0.10, x: 0.3, y: 0.3)  // записано
        XCTAssertEqual(acc.timeline.events.map(\.t), [0.00, 0.10])
    }

    func testClicksAlwaysRecordedAndClamped() {
        var acc = CursorEventAccumulator()
        acc.recordClick(t: 0.01, x: 1.5, y: -0.5, down: true)
        acc.recordClick(t: 0.02, x: 0.5, y: 0.5, down: false)
        XCTAssertEqual(acc.timeline.events.map(\.type), [.down, .up])
        XCTAssertEqual(acc.timeline.events[0].x, 1.0)
        XCTAssertEqual(acc.timeline.events[0].y, 0.0)
    }

    func testKeyEvent() {
        var acc = CursorEventAccumulator()
        acc.recordKey(t: 3)
        XCTAssertEqual(acc.timeline.events, [CursorEvent(t: 3, x: 0, y: 0, type: .key)])
    }

    func testMoveClamp() {
        var acc = CursorEventAccumulator()
        acc.recordMove(t: 0, x: -1, y: 2)
        XCTAssertEqual(acc.timeline.events[0].x, 0)
        XCTAssertEqual(acc.timeline.events[0].y, 1)
    }
}
