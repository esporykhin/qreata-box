import XCTest
@testable import EditModel

final class TimelineTests: XCTestCase {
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
}
