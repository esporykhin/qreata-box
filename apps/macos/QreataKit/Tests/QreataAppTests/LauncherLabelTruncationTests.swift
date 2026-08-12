import XCTest
@testable import QreataApp

final class LauncherLabelTruncationTests: XCTestCase {
    func test_truncated_leavesShortTextUnchanged() {
        XCTAssertEqual(LauncherLabelTruncation.truncated("HD-камера", to: 10), "HD-камера")
    }

    func test_truncated_leavesExactLengthTextUnchanged() {
        XCTAssertEqual(LauncherLabelTruncation.truncated("1234567890", to: 10), "1234567890")
    }

    func test_truncated_cutsLongTextAndAppendsEllipsis() {
        XCTAssertEqual(LauncherLabelTruncation.truncated("Logitech Brio Ultra HD", to: 10), "Logitech B…")
    }

    func test_truncated_handlesEmptyString() {
        XCTAssertEqual(LauncherLabelTruncation.truncated("", to: 10), "")
    }

    func test_truncated_handlesZeroMaxLength() {
        XCTAssertEqual(LauncherLabelTruncation.truncated("Микрофон MacBook Pro", to: 0), "…")
    }

    func test_truncated_countsUnicodeScalarsAsSingleCharacters() {
        // Cyrillic labels ("Микрофон встроенный") must truncate by character count, not
        // byte count — a naive `.prefix` on UTF-8 bytes would split multi-byte scalars.
        XCTAssertEqual(LauncherLabelTruncation.truncated("Микрофон встроенный", to: 8), "Микрофон…")
    }
}
