import XCTest
@testable import QreataApp

/// Replaces `EditorPanelTabTests` — `EditorPanelTab` (the old two-tab "Эффекты"/
/// "Транскрипт" split) is gone; `EditorTool` is the new left-rail destination list
/// driving the shell's contextual panel.
final class EditorToolTests: XCTestCase {

    // MARK: - Titles

    func testAllTitlesAreNonEmpty() {
        for tool in EditorTool.allCases {
            XCTAssertFalse(tool.title.isEmpty, "\(tool) has an empty title")
        }
    }

    func testAllTitlesAreDistinct() {
        let titles = Set(EditorTool.allCases.map(\.title))
        XCTAssertEqual(titles.count, EditorTool.allCases.count)
    }

    func testTitlesAreTheExpectedRussianStrings() {
        XCTAssertEqual(EditorTool.cut.title, "Обрезка")
        XCTAssertEqual(EditorTool.layout.title, "Макет")
        XCTAssertEqual(EditorTool.zoom.title, "Зум")
        XCTAssertEqual(EditorTool.style.title, "Стиль")
        XCTAssertEqual(EditorTool.cursor.title, "Курсор")
        XCTAssertEqual(EditorTool.audio.title, "Аудио")
    }

    // MARK: - Raw values (stable — used for persistence/analytics keys)

    func testRawValuesAreStable() {
        XCTAssertEqual(EditorTool.cut.rawValue, "cut")
        XCTAssertEqual(EditorTool.layout.rawValue, "layout")
        XCTAssertEqual(EditorTool.zoom.rawValue, "zoom")
        XCTAssertEqual(EditorTool.style.rawValue, "style")
        XCTAssertEqual(EditorTool.cursor.rawValue, "cursor")
        XCTAssertEqual(EditorTool.audio.rawValue, "audio")
    }

    func testIdMatchesRawValue() {
        for tool in EditorTool.allCases {
            XCTAssertEqual(tool.id, tool.rawValue)
        }
    }

    func testSystemImagesAreNonEmpty() {
        for tool in EditorTool.allCases {
            XCTAssertFalse(tool.systemImage.isEmpty, "\(tool) has an empty systemImage")
        }
    }

    // MARK: - Availability matrix

    func testNoTracksOnlyCoreThreeAvailable() {
        let tools = EditorTool.available(hasCamera: false, hasCursor: false, hasMic: false)
        XCTAssertEqual(tools, [.cut, .layout, .zoom, .privacy])
    }

    func testCameraAddsStyle() {
        let tools = EditorTool.available(hasCamera: true, hasCursor: false, hasMic: false)
        XCTAssertEqual(tools, [.cut, .layout, .zoom, .style, .privacy])
    }

    func testCursorAddsCursorTool() {
        let tools = EditorTool.available(hasCamera: false, hasCursor: true, hasMic: false)
        XCTAssertEqual(tools, [.cut, .layout, .zoom, .cursor, .privacy])
    }

    func testMicAddsAudio() {
        let tools = EditorTool.available(hasCamera: false, hasCursor: false, hasMic: true)
        XCTAssertEqual(tools, [.cut, .layout, .zoom, .audio, .privacy])
    }

    func testAllTracksAvailableMatchesAllCases() {
        let tools = EditorTool.available(hasCamera: true, hasCursor: true, hasMic: true)
        XCTAssertEqual(tools, EditorTool.allCases)
    }
}
