import XCTest
@testable import Transcription

final class WhisperLanguageTests: XCTestCase {
    func testAutoLeavesLanguageUnsetForDetection() {
        XCTAssertNil(WhisperKitEngineLive.whisperLanguageCode(fromLocale: "auto"))
    }

    func testExplicitLocaleUsesISOCode() {
        XCTAssertEqual(WhisperKitEngineLive.whisperLanguageCode(fromLocale: "en-US"), "en")
    }
}
