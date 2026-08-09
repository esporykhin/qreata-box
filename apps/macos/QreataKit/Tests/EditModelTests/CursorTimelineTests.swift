import XCTest
@testable import EditModel

final class CursorTimelineTests: XCTestCase {
    let timeline = CursorTimeline(events: [
        CursorEvent(t: 1, x: 0.0, y: 0.0, type: .move),
        CursorEvent(t: 2, x: 1.0, y: 0.5, type: .move),
        CursorEvent(t: 2.5, x: 1.0, y: 0.5, type: .down),
    ])

    func testPositionInterpolates() {
        let p = timeline.position(at: 1.5)
        XCTAssertEqual(p?.x ?? -1, 0.5, accuracy: 1e-9)
        XCTAssertEqual(p?.y ?? -1, 0.25, accuracy: 1e-9)
    }

    func testPositionClampsToEnds() {
        XCTAssertEqual(timeline.position(at: 0)?.x, 0.0)
        XCTAssertEqual(timeline.position(at: 99)?.x, 1.0)
        XCTAssertNil(CursorTimeline(events: []).position(at: 1))
    }

    func testClicksInRange() {
        XCTAssertEqual(timeline.clicks(in: TimeRange(start: 2, end: 3)).count, 1)
        XCTAssertEqual(timeline.clicks(in: TimeRange(start: 0, end: 1)).count, 0)
    }

    func testJSONFormat() throws {
        let data = try JSONEncoder().encode(timeline)
        let decoded = try JSONDecoder().decode(CursorTimeline.self, from: data)
        XCTAssertEqual(decoded, timeline)
    }
}
