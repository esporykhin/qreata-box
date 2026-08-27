import XCTest
@testable import EditModel

final class AutoZoomPlannerTests: XCTestCase {
    func testEmptyTimelinePreservesExistingRegions() {
        let existing = [zoom(id: "manual", start: 3, end: 4)]

        let result = AutoZoomPlanner.plan(timeline: CursorTimeline(events: []),
                                          in: TimeRange(start: 0, end: 10),
                                          sourceDuration: 10,
                                          existingRegions: existing)

        XCTAssertEqual(result, existing)
    }

    func testSingleClickCreatesZoomAtClickPosition() throws {
        let result = AutoZoomPlanner.plan(timeline: CursorTimeline(events: [click(at: 4, x: 0.2, y: 0.8)]),
                                          in: TimeRange(start: 0, end: 10), sourceDuration: 10)

        let region = try XCTUnwrap(result.first)
        XCTAssertEqual(region.id, "auto-zoom-0")
        XCTAssertEqual(region.startTime, 3.75)
        XCTAssertEqual(region.endTime, 5.75)
        XCTAssertEqual(region.x, 20, accuracy: 1e-9)
        XCTAssertEqual(region.y, 80, accuracy: 1e-9)
    }

    func testNearbyClicksCreateOneRegionThatCoversTheWholeGroup() throws {
        let timeline = CursorTimeline(events: [click(at: 2, x: 0.1, y: 0.2), click(at: 2.4, x: 0.7, y: 0.6)])

        let result = AutoZoomPlanner.plan(timeline: timeline,
                                          in: TimeRange(start: 0, end: 10), sourceDuration: 10)

        let region = try XCTUnwrap(result.first)
        XCTAssertEqual(result.count, 1)
        XCTAssertLessThanOrEqual(region.startTime, 2)
        XCTAssertGreaterThanOrEqual(region.endTime, 2.4)
        XCTAssertEqual(region.x, 70, accuracy: 1e-9)
        XCTAssertEqual(region.y, 60, accuracy: 1e-9)
    }

    func testPermutedEventsProduceTheSamePlan() {
        let events = [click(at: 5, x: 0.2), click(at: 1, x: 0.4), click(at: 5, x: 0.8)]
        let settings = AutoZoomPlanner.Settings(nearbyClickThreshold: 0)

        let first = AutoZoomPlanner.plan(timeline: CursorTimeline(events: events),
                                         in: TimeRange(start: 0, end: 10), sourceDuration: 10, settings: settings)
        let second = AutoZoomPlanner.plan(timeline: CursorTimeline(events: Array(events.reversed())),
                                          in: TimeRange(start: 0, end: 10), sourceDuration: 10, settings: settings)

        XCTAssertEqual(first, second)
        XCTAssertEqual(first.map(\.id), ["auto-zoom-0", "auto-zoom-1"])
    }

    func testCandidatesStayWithinSourceAndRequestedInterval() {
        let settings = AutoZoomPlanner.Settings(duration: 1, nearbyClickThreshold: 0)
        let result = AutoZoomPlanner.plan(timeline: CursorTimeline(events: [click(at: 0.1), click(at: 9.9)]),
                                          in: TimeRange(start: -5, end: 50), sourceDuration: 10, settings: settings)

        XCTAssertEqual(result.map(\.startTime), [0, 9])
        XCTAssertEqual(result.map(\.endTime), [1, 10])
    }

    func testCandidateShiftsToTheNearestFreePositionThatStillCoversItsClick() throws {
        let existing = [zoom(id: "manual", start: 0, end: 2.5)]
        let result = AutoZoomPlanner.plan(timeline: CursorTimeline(events: [click(at: 2.6)]),
                                          in: TimeRange(start: 0, end: 10), sourceDuration: 10,
                                          existingRegions: existing)

        let region = try XCTUnwrap(result.last)
        XCTAssertEqual(region.startTime, 2.5)
        XCTAssertLessThanOrEqual(region.startTime, 2.6)
        XCTAssertGreaterThanOrEqual(region.endTime, 2.6)
        assertNoOverlaps(result)
    }

    func testOverlappingExistingRegionSkipsOnlyItsCandidate() {
        let existing = [zoom(id: "manual", start: 3, end: 6)]
        let timeline = CursorTimeline(events: [click(at: 4), click(at: 8)])

        let result = AutoZoomPlanner.plan(timeline: timeline,
                                          in: TimeRange(start: 0, end: 10), sourceDuration: 10,
                                          existingRegions: existing)

        XCTAssertEqual(result.map(\.id), ["manual", "auto-zoom-1"])
        XCTAssertEqual(result[1].startTime, 7.75)
        assertNoOverlaps(result)
    }

    func testNewCandidatesNeverOverlapEachOther() {
        let settings = AutoZoomPlanner.Settings(nearbyClickThreshold: 0)
        let result = AutoZoomPlanner.plan(timeline: CursorTimeline(events: [click(at: 2), click(at: 3)]),
                                          in: TimeRange(start: 0, end: 10), sourceDuration: 10, settings: settings)

        XCTAssertEqual(result.count, 1)
        assertNoOverlaps(result)
    }

    func testExistingAutoZoomIDMakesPlanningIdempotent() {
        let existing = [zoom(id: "auto-zoom-0", start: 1.75, end: 3.75)]
        let result = AutoZoomPlanner.plan(timeline: CursorTimeline(events: [click(at: 2)]),
                                          in: TimeRange(start: 0, end: 10), sourceDuration: 10,
                                          existingRegions: existing)

        XCTAssertEqual(result, existing)
    }

    func testRecognizesOnlyPlannerOwnedRegions() {
        XCTAssertTrue(AutoZoomPlanner.isAutomaticallyGenerated(zoom(id: "auto-zoom-4", start: 1, end: 3)))
        XCTAssertFalse(AutoZoomPlanner.isAutomaticallyGenerated(zoom(id: "manual", start: 1, end: 3)))
    }

    func testInvalidCoordinatesAreIgnoredOrClamped() throws {
        let timeline = CursorTimeline(events: [
            CursorEvent(t: .nan, x: 0.5, y: 0.5, type: .down),
            click(at: 2, x: -0.5, y: 1.5)
        ])

        let result = AutoZoomPlanner.plan(timeline: timeline,
                                          in: TimeRange(start: 0, end: 10), sourceDuration: 10)

        let region = try XCTUnwrap(result.first)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(region.x, 0)
        XCTAssertEqual(region.y, 100)
    }

    func testInvalidSettingsFallBackToSafeValues() throws {
        let settings = AutoZoomPlanner.Settings(duration: .nan, leadIn: .nan,
                                                nearbyClickThreshold: .nan, idPrefix: "")
        let result = AutoZoomPlanner.plan(timeline: CursorTimeline(events: [click(at: 2)]),
                                          in: TimeRange(start: 0, end: 10), sourceDuration: 10,
                                          settings: settings)

        let region = try XCTUnwrap(result.first)
        XCTAssertEqual(region.id, "auto-zoom-0")
        XCTAssertEqual(region.startTime, 2)
        XCTAssertEqual(region.endTime, 4)
    }

    func testInvalidExistingLayoutDoesNotCreateRegions() {
        let overlapping = [zoom(id: "first", start: 1, end: 3), zoom(id: "second", start: 2, end: 4)]

        let result = AutoZoomPlanner.plan(timeline: CursorTimeline(events: [click(at: 2)]),
                                          in: TimeRange(start: 0, end: 10), sourceDuration: 10,
                                          existingRegions: overlapping)

        XCTAssertEqual(result, overlapping)
    }

    func testShortOrInvertedIntervalProducesNoZooms() {
        let timeline = CursorTimeline(events: [click(at: 1)])

        XCTAssertTrue(AutoZoomPlanner.plan(timeline: timeline,
                                            in: TimeRange(start: 1, end: 1.2), sourceDuration: 10).isEmpty)
        XCTAssertTrue(AutoZoomPlanner.plan(timeline: timeline,
                                            in: TimeRange(start: 2, end: 1), sourceDuration: 10).isEmpty)
    }

    private func click(at time: Double, x: Double = 0.5, y: Double = 0.5) -> CursorEvent {
        CursorEvent(t: time, x: x, y: y, type: .down)
    }

    private func zoom(id: String, start: Double, end: Double) -> ZoomRegion {
        ZoomRegion(id: id, startTime: start, endTime: end, zoom: 2,
                   x: 50, y: 50, easeIn: 0.5, easeOut: 0.5)
    }

    private func assertNoOverlaps(_ regions: [ZoomRegion], file: StaticString = #filePath, line: UInt = #line) {
        let sorted = regions.sorted { $0.startTime < $1.startTime }
        for pair in zip(sorted, sorted.dropFirst()) {
            XCTAssertLessThanOrEqual(pair.0.endTime, pair.1.startTime, file: file, line: line)
        }
    }
}
