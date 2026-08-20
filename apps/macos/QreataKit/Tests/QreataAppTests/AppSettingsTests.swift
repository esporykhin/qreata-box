import XCTest
@testable import QreataApp

final class AppSettingsTests: XCTestCase {
    var defaults: UserDefaults!
    var suiteName: String!

    override func setUpWithError() throws {
        suiteName = "qreata-app-settings-test-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    func testDefaultRecordingsDirectoryIsNil() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertNil(settings.recordingsDirectory)
    }

    func testDefaultEffectiveRecordingsDirectoryFallsBackToDefaultProjectDirectory() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.effectiveRecordingsDirectory, RecorderViewModel.defaultProjectDirectory)
    }

    func testRecordingsDirectoryRoundTrip() {
        let settings = AppSettings(defaults: defaults)
        let url = URL(fileURLWithPath: "/tmp/qreata-custom-recordings")
        settings.recordingsDirectory = url
        XCTAssertEqual(settings.recordingsDirectory, url)
        XCTAssertEqual(settings.effectiveRecordingsDirectory, url)
    }

    func testRecordingsDirectoryClearsBackToNil() {
        let settings = AppSettings(defaults: defaults)
        settings.recordingsDirectory = URL(fileURLWithPath: "/tmp/qreata-custom-recordings")
        settings.recordingsDirectory = nil
        XCTAssertNil(settings.recordingsDirectory)
        XCTAssertEqual(settings.effectiveRecordingsDirectory, RecorderViewModel.defaultProjectDirectory)
    }

    func testDefaultCountdownSecondsIsZero() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.countdownSeconds, 0)
    }

    func testCountdownSecondsRoundTripForAllowedValues() {
        let settings = AppSettings(defaults: defaults)
        settings.countdownSeconds = 3
        XCTAssertEqual(settings.countdownSeconds, 3)
        settings.countdownSeconds = 5
        XCTAssertEqual(settings.countdownSeconds, 5)
        settings.countdownSeconds = 0
        XCTAssertEqual(settings.countdownSeconds, 0)
    }

    func testInvalidCountdownSecondsReadsAsZero() {
        let settings = AppSettings(defaults: defaults)
        settings.countdownSeconds = 4
        XCTAssertEqual(settings.countdownSeconds, 0)
    }

    func testStoredKeys() {
        let settings = AppSettings(defaults: defaults)
        settings.recordingsDirectory = URL(fileURLWithPath: "/tmp/qreata-custom-recordings")
        settings.countdownSeconds = 5
        XCTAssertEqual(defaults.string(forKey: "settings.recordingsDirectory"), "/tmp/qreata-custom-recordings")
        XCTAssertEqual(defaults.integer(forKey: "settings.countdownSeconds"), 5)
    }

    func testDefaultGoogleClientIDIsNil() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertNil(settings.googleClientID)
    }

    func testGoogleClientIDRoundTrip() {
        let settings = AppSettings(defaults: defaults)
        settings.googleClientID = "abc123.apps.googleusercontent.com"
        XCTAssertEqual(settings.googleClientID, "abc123.apps.googleusercontent.com")
        XCTAssertEqual(defaults.string(forKey: "settings.googleClientID"), "abc123.apps.googleusercontent.com")
    }

    func testGoogleClientIDTrimsWhitespace() {
        let settings = AppSettings(defaults: defaults)
        settings.googleClientID = "  abc123.apps.googleusercontent.com  \n"
        XCTAssertEqual(settings.googleClientID, "abc123.apps.googleusercontent.com")
    }

    func testGoogleClientIDEmptyOrWhitespaceReadsAsNil() {
        let settings = AppSettings(defaults: defaults)
        settings.googleClientID = "some-id"
        settings.googleClientID = ""
        XCTAssertNil(settings.googleClientID)

        settings.googleClientID = "some-id"
        settings.googleClientID = "   "
        XCTAssertNil(settings.googleClientID)
    }

    func testGoogleClientIDClearsBackToNil() {
        let settings = AppSettings(defaults: defaults)
        settings.googleClientID = "some-id"
        settings.googleClientID = nil
        XCTAssertNil(settings.googleClientID)
        XCTAssertNil(defaults.string(forKey: "settings.googleClientID"))
    }
}
