import XCTest
@testable import QreataApp

final class LibraryGridLayoutTests: XCTestCase {
    func testNarrowLibraryFallsBackToOneColumn() {
        XCTAssertEqual(LibraryGridLayout.columnCount(for: 300), 1)
    }

    func testTwoColumnsOnlyWhenBothMinimumWidthsFit() {
        XCTAssertEqual(LibraryGridLayout.columnCount(for: 520), 1)
        XCTAssertEqual(LibraryGridLayout.columnCount(for: 584), 2)
    }

    func testWideLibraryAddsColumnsWithoutOverlappingCells() {
        XCTAssertEqual(LibraryGridLayout.columnCount(for: 840), 3)
    }
}
