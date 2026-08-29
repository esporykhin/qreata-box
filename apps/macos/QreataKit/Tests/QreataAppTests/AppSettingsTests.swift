import XCTest
import Recorder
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

    func testCaptureSourceAndPrivacyPolicyRoundTripAsCodableSettings() throws {
        let settings = AppSettings(defaults: defaults)
        let rect = try NormalizedRect(x: 0.1, y: 0.2, width: 0.5, height: 0.5)
        let target = CaptureTarget.area(CaptureAreaTarget(displayID: 7, normalizedRect: rect))
        let privacy = CapturePrivacyPolicy(excludedApplicationBundleIdentifiers: ["com.example.secret"],
                                           excludedWindowIDs: [42])
        settings.captureTarget = target
        settings.capturePrivacyPolicy = privacy
        XCTAssertEqual(settings.captureTarget, target)
        XCTAssertEqual(settings.capturePrivacyPolicy, privacy)
    }

    func testAppLanguageRoundTripsAndDefaultsToSystem() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.appLanguage, .system)

        settings.appLanguage = .english
        XCTAssertEqual(settings.appLanguage, .english)

        settings.appLanguage = .russian
        XCTAssertEqual(settings.appLanguage, .russian)
    }

    func testFocusReminderDefaultsOnAndRoundTrips() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertTrue(settings.focusReminderEnabled)

        settings.focusReminderEnabled = false
        XCTAssertFalse(settings.focusReminderEnabled)

        settings.focusReminderEnabled = true
        XCTAssertTrue(settings.focusReminderEnabled)
    }
}
