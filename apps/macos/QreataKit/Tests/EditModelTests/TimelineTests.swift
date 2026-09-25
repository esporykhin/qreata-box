import XCTest
@testable import EditModel

final class TimelineTests: XCTestCase {
    func testRealCutBoundariesAdvanceToFollowingSegmentAtEverySpeed() {
        for speed in [1.0, 2.0, 4.0] {
            let segments = [
                EditSegment(id: "a", start: 2.8507592104877157, end: 9.442972232),
                EditSegment(id: "b", start: 9.442972232, end: 72.33333333333331, speed: speed),
                EditSegment(id: "c", start: 96.239017791, end: 125.014274162),
                EditSegment(id: "d", start: 130.14987552751575, end: 178.67425747699997),
                EditSegment(id: "e", start: 211.05257779199997, end: 338.81794999999966)
            ]
            var boundary = 0.0
            for index in 1..<segments.count {
                boundary += segments[index - 1].editedDuration
                for time in [boundary, boundary.nextDown, boundary.nextUp] {
                    XCTAssertEqual(Timeline.sourceTime(forEdited: time, in: segments), segments[index].start, accuracy: 1e-8)
                    XCTAssertEqual(Timeline.segment(atEdited: time, in: segments)?.id, segments[index].id)
                }
                let inCut = (segments[index - 1].end + segments[index].start) / 2
                let mapped = Timeline.editedTime(forSource: inCut, in: segments)
                XCTAssertEqual(Timeline.sourceTime(forEdited: mapped, in: segments), segments[index].start, accuracy: 1e-8)
                XCTAssertEqual(Timeline.segment(atEdited: boundary - 0.0001, in: segments)?.id, segments[index - 1].id)
            }
        }
    }

    // два сегмента: [1,3] и [5,6] → edited-длительность 3
    let segs = [EditSegment(id: "a", start: 1, end: 3),
                EditSegment(id: "b", start: 5, end: 6)]

    func testEditedDuration() {
        XCTAssertEqual(Timeline.editedDuration(segs), 3, accuracy: 1e-9)
        XCTAssertEqual(Timeline.editedDuration([]), 0)
    }

    func testEditedToSource() {
        XCTAssertEqual(Timeline.sourceTime(forEdited: 0, in: segs), 1)
        XCTAssertEqual(Timeline.sourceTime(forEdited: 1.5, in: segs), 2.5)
        XCTAssertEqual(Timeline.sourceTime(forEdited: 2.0, in: segs), 5)   // граница
        XCTAssertEqual(Timeline.sourceTime(forEdited: 2.5, in: segs), 5.5)
        XCTAssertEqual(Timeline.sourceTime(forEdited: 99, in: segs), 6)    // кламп
    }

    func testSourceToEdited() {
        XCTAssertEqual(Timeline.editedTime(forSource: 1, in: segs), 0)
        XCTAssertEqual(Timeline.editedTime(forSource: 2.5, in: segs), 1.5)
        XCTAssertEqual(Timeline.editedTime(forSource: 4, in: segs), 2)     // в вырезке → старт "b"
        XCTAssertEqual(Timeline.editedTime(forSource: 5.5, in: segs), 2.5)
        XCTAssertEqual(Timeline.editedTime(forSource: 99, in: segs), 3)    // после всех
        XCTAssertEqual(Timeline.editedTime(forSource: 0.5, in: segs), 0)   // до первого
    }

    func testSegmentSpeedChangesBothTimelineDirections() {
        let segments = [EditSegment(id: "fast", start: 0, end: 4, speed: 2),
                        EditSegment(id: "normal", start: 8, end: 10)]
        XCTAssertEqual(Timeline.editedDuration(segments), 4)
        XCTAssertEqual(Timeline.sourceTime(forEdited: 1, in: segments), 2)
        XCTAssertEqual(Timeline.sourceTime(forEdited: 2, in: segments), 8)
        XCTAssertEqual(Timeline.editedTime(forSource: 3, in: segments), 1.5)
        XCTAssertEqual(Timeline.editedTime(forSource: 9, in: segments), 3)
    }

    func testLegacySegmentDecodesWithNeutralOptions() throws {
        let data = Data(#"{"id":"old","start":0,"end":3}"#.utf8)
        let segment = try JSONDecoder().decode(EditSegment.self, from: data)
        XCTAssertEqual(segment.speed, 1)
        XCTAssertFalse(segment.muted)
    }
}
