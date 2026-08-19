import XCTest
@testable import QreataApp

final class RecordingsLibraryModelTests: XCTestCase {
    func testBlankQueryReturnsAll() {
        let entries = [
            RecordingEntry(url: URL(fileURLWithPath: "/tmp/a.qreataproj"), title: "Демо фичи",
                           duration: 12, dateText: "18 авг, 10:00"),
            RecordingEntry(url: URL(fileURLWithPath: "/tmp/b.qreataproj"), title: "Созвон",
                           duration: 30, dateText: "17 авг, 09:00")
        ]
        XCTAssertEqual(RecordingsLibraryModel.filtered(entries, query: "  "), entries)
    }

    func testFilterMatchesTitleCaseInsensitively() {
        let entries = [
            RecordingEntry(url: URL(fileURLWithPath: "/tmp/a.qreataproj"), title: "Демо фичи",
                           duration: 12, dateText: "18 авг, 10:00")
        ]
        XCTAssertEqual(RecordingsLibraryModel.filtered(entries, query: "демо"), entries)
    }

    func testFilterMatchesDateText() {
        let entries = [
            RecordingEntry(url: URL(fileURLWithPath: "/tmp/a.qreataproj"), title: "Демо фичи",
                           duration: 12, dateText: "18 авг, 10:00")
        ]
        XCTAssertEqual(RecordingsLibraryModel.filtered(entries, query: "18 авг"), entries)
    }

    func testFilterExcludesNonMatches() {
        let entries = [
            RecordingEntry(url: URL(fileURLWithPath: "/tmp/a.qreataproj"), title: "Демо фичи",
                           duration: 12, dateText: "18 авг, 10:00")
        ]
        XCTAssertEqual(RecordingsLibraryModel.filtered(entries, query: "xyz"), [])
    }
}
