import XCTest
import Recorder
@testable import QreataApp

final class LocalizationTests: XCTestCase {
    func testRussianAndEnglishResourcesContainStableToolLabels() {
        XCTAssertEqual(QreataL10n.tr("editor.tool.cut", locale: Locale(identifier: "ru")), "Обрезка")
        XCTAssertEqual(QreataL10n.tr("editor.tool.cut", locale: Locale(identifier: "en")), "Trim")
        XCTAssertEqual(QreataL10n.tr("settings.title", locale: Locale(identifier: "ru")), "Настройки")
        XCTAssertEqual(QreataL10n.tr("settings.title", locale: Locale(identifier: "en")), "Settings")
    }

    func testUnknownKeyFallsBackToSemanticKey() {
        XCTAssertEqual(QreataL10n.tr("future.key", locale: Locale(identifier: "ru")), "future.key")
        XCTAssertEqual(QreataL10n.tr("future.key", locale: Locale(identifier: "en")), "future.key")
    }

    func testLocalizedFormatStringPreservesArguments() {
        XCTAssertEqual(QreataL10n.tr("settings.seconds", locale: Locale(identifier: "en")), "%d sec")
        XCTAssertEqual(QreataL10n.tr("settings.seconds", locale: Locale(identifier: "ru")), "%d сек")
        XCTAssertEqual(String(format: QreataL10n.tr("settings.seconds", locale: Locale(identifier: "en")), 5), "5 sec")
        XCTAssertEqual(String(format: QreataL10n.tr("settings.seconds", locale: Locale(identifier: "ru")), 5), "5 сек")
    }

    func testLanguageSettingsAreLocalized() {
        XCTAssertEqual(QreataL10n.tr("settings.language", locale: Locale(identifier: "en")), "Language")
        XCTAssertEqual(QreataL10n.tr("settings.language", locale: Locale(identifier: "ru")), "Язык")
        XCTAssertEqual(QreataL10n.tr("settings.languageSystem", locale: Locale(identifier: "en")), "System")
        XCTAssertEqual(QreataL10n.tr("settings.languageSystem", locale: Locale(identifier: "ru")), "Как в системе")
    }

    func testDiskSafetyAndLiveHealthWarningsAreLocalizedInBothSupportedLanguages() {
        XCTAssertNotEqual(QreataL10n.tr("recording.insufficientDisk", locale: Locale(identifier: "ru")),
                          "recording.insufficientDisk")
        XCTAssertNotEqual(QreataL10n.tr("recording.insufficientDisk", locale: Locale(identifier: "en")),
                          "recording.insufficientDisk")
        XCTAssertEqual(QreataL10n.format("capture.health.track.stale",
                                         QreataL10n.tr("capture.health.track.screen")),
                       QreataL10n.tr("capture.health.track.stale").replacingOccurrences(of: "%@", with: QreataL10n.tr("capture.health.track.screen")))
    }

    func testCaptureTargetErrorsHaveRussianAndEnglishMessagesWithoutRecorderStrings() {
        let cases: [(CaptureTargetError, String, String)] = [
            (.targetNotFound(.display), "Выбранный дисплей", "selected display"),
            (.targetNotFound(.window), "Выбранное окно", "selected window"),
            (.applicationSpansMultipleDisplays, "нескольких дисплеях", "multiple displays")
        ]
        for (error, russianFragment, englishFragment) in cases {
            XCTAssertTrue(CaptureTargetErrorMessage.text(error, locale: Locale(identifier: "ru")).contains(russianFragment))
            XCTAssertTrue(CaptureTargetErrorMessage.text(error, locale: Locale(identifier: "en")).localizedCaseInsensitiveContains(englishFragment))
        }
    }
}
