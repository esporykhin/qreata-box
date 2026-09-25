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

    func testRecordedClickCapabilityIgnoresMovementOnlyTimeline() {
        XCTAssertTrue(timeline.hasRecordedClicks)
        XCTAssertFalse(CursorTimeline(events: [
            CursorEvent(t: 0, x: 0.1, y: 0.2, type: .move),
            CursorEvent(t: 1, x: 0.8, y: 0.7, type: .move)
        ]).hasRecordedClicks)
    }

    func testClickHighlightsExposeOnlyCurrentlyVisibleDownEvents() throws {
        let highlights = timeline.clickHighlights(at: 2.5, size: 2)
        let highlight = try XCTUnwrap(highlights.first)

        XCTAssertEqual(highlights.count, 1)
        XCTAssertEqual(highlight.x, 1)
        XCTAssertEqual(highlight.y, 0.5)
        XCTAssertEqual(highlight.radius, 40, accuracy: 0.001)
        XCTAssertEqual(highlight.alpha, 0.5, accuracy: 0.001)

        // The common model output expires the same way for every renderer.
        XCTAssertTrue(timeline.clickHighlights(at: 2.86, size: 2).isEmpty)
    }

    func testClickHighlightsIgnoreMouseUpEvents() {
        let timeline = CursorTimeline(events: [
            CursorEvent(t: 1, x: 0.4, y: 0.6, type: .move),
            CursorEvent(t: 1.1, x: 0.4, y: 0.6, type: .up)
        ])

        XCTAssertTrue(timeline.clickHighlights(at: 1.1, size: 1).isEmpty)
    }

    func testJSONFormat() throws {
        let data = try JSONEncoder().encode(timeline)
        let decoded = try JSONDecoder().decode(CursorTimeline.self, from: data)
        XCTAssertEqual(decoded, timeline)
    }

    func testManyEventsFindCorrectPositionAndClickWindow() {
        var events = (0..<12_000).map { index in
            CursorEvent(t: Double(index) / 30, x: Double(index) / 12_000,
                        y: 0.5, type: index == 7_500 ? .down : .move)
        }
        events.insert(CursorEvent(t: 250.01, x: 0, y: 0, type: .key), at: 0)
        let indexed = CursorTimeline(events: events)
        XCTAssertEqual(indexed.position(at: 250.02)?.x ?? -1, 7_500.6 / 12_000, accuracy: 1e-6)
        XCTAssertEqual(indexed.clicks(in: TimeRange(start: 249.9, end: 250.1)).count, 1)
        XCTAssertEqual(indexed.clicks(in: TimeRange(start: 251, end: 252)).count, 0)
    }
}
