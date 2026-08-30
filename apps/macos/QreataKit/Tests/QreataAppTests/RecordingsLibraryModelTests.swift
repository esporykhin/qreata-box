import XCTest
@testable import QreataApp

final class RecordingsLibraryModelTests: XCTestCase {
    func testStatisticsAggregatesCountSizeAndDuration() {
        let entries = [
            RecordingEntry(url: URL(fileURLWithPath: "/tmp/a.qreataproj"), title: "A",
                           duration: 12, dateText: "date", fileSizeBytes: 100),
            RecordingEntry(url: URL(fileURLWithPath: "/tmp/b.qreataproj"), title: "B",
                           duration: 8, dateText: "date", fileSizeBytes: 250),
            RecordingEntry(url: URL(fileURLWithPath: "/tmp/c.qreataproj"), title: "C",
                           duration: nil, dateText: "date", fileSizeBytes: nil)
        ]

        XCTAssertEqual(RecordingsLibraryModel.statistics(for: entries),
                       LibraryStatistics(recordingCount: 3, totalSizeBytes: 350, totalDurationSeconds: 20))
    }

    func testStatisticsForEmptyLibraryAreZero() {
        XCTAssertEqual(RecordingsLibraryModel.statistics(for: []),
                       LibraryStatistics(recordingCount: 0, totalSizeBytes: 0, totalDurationSeconds: 0))
    }

    func testSelectedEntriesKeepLibraryOrderAndIgnoreUnknownIDs() {
        let first = RecordingEntry(url: URL(fileURLWithPath: "/tmp/a.qreataproj"), title: "A",
                                   duration: 1, dateText: "date")
        let second = RecordingEntry(url: URL(fileURLWithPath: "/tmp/b.qreataproj"), title: "B",
                                    duration: 1, dateText: "date")
        let unknown = URL(fileURLWithPath: "/tmp/unknown.qreataproj")

        XCTAssertEqual(RecordingsLibraryModel.selectedEntries(
            in: [first, second], ids: [second.id, unknown]
        ), [second])
    }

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
