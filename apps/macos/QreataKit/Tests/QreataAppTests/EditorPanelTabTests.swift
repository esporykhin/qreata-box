import XCTest
@testable import QreataApp

final class EditorPanelTabTests: XCTestCase {
    func testAllCasesHaveDistinctRussianTitles() {
        let titles = Set(EditorPanelTab.allCases.map(\.title))
        XCTAssertEqual(titles.count, EditorPanelTab.allCases.count)
        XCTAssertEqual(titles, ["Эффекты", "Транскрипт"])
    }

    func testIdMatchesRawValue() {
        for tab in EditorPanelTab.allCases {
            XCTAssertEqual(tab.id, tab.rawValue)
        }
    }

    func testEffectsIsTheDefaultFirstTab() {
        XCTAssertEqual(EditorPanelTab.allCases.first, .effects)
    }
}
