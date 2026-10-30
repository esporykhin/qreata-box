import XCTest
@testable import QreataApp

@MainActor
final class UsageMeasurementTests: XCTestCase {
    private var suites: [String] = []
    private func defaults() -> UserDefaults {
        let name = "qreata.measurement.tests.\(UUID())"
        suites.append(name)
        return UserDefaults(suiteName: name)!
    }
    override func tearDown() { for suite in suites { UserDefaults().removePersistentDomain(forName: suite) } }

    func testNoNetworkOrIdentityBeforeConsent() async {
        var calls = 0
        let store = defaults()
        let usage = UsageMeasurement(defaults: store, existingInstallation: false, send: { _ in calls += 1; return true })
        usage.begin(); usage.record(.firstRecording); usage.record(.firstExport)
        await Task.yield()
        XCTAssertEqual(calls, 0)
        let object = try! JSONSerialization.jsonObject(with: store.data(forKey: UsageMeasurement.storageKey)!) as! [String: Any]
        XCTAssertNil(object["installationID"])
        usage.setConsent(false)
        usage.begin()
        XCTAssertEqual(calls, 0)
    }

    func testUpgradeClassificationAndOneEventAcrossRestarts() async {
        let store = defaults()
        let sent = expectation(description: "three milestones")
        sent.expectedFulfillmentCount = 3
        var payloads: [UsageMeasurement.Payload] = []
        let usage = UsageMeasurement(defaults: store, existingInstallation: true, version: "0.1.9", isTest: true, send: {
            payloads.append($0); sent.fulfill(); return true
        })
        usage.setConsent(true)
        usage.record(.firstRecording); usage.record(.firstRecording)
        usage.record(.firstExport); usage.record(.firstExport)
        await fulfillment(of: [sent], timeout: 3)
        await Task.yield()
        XCTAssertEqual(Set(payloads.map(\.event)).count, 3)
        XCTAssertEqual(Set(payloads.map(\.installation_id)).count, 1)
        XCTAssertTrue(payloads.allSatisfy { $0.installation_kind == "existing" && $0.is_test })
        let restarted = UsageMeasurement(defaults: store, existingInstallation: false, send: { _ in XCTFail("already acknowledged"); return true })
        restarted.begin(); restarted.record(.firstExport)
        await Task.yield()
        usage.setConsent(false); restarted.setConsent(false)
    }

    func testOfflineQueuePersistsAndRetriesSameIdentity() async {
        let store = defaults()
        let attempted = expectation(description: "offline attempt")
        var original: UsageMeasurement.Payload?
        var offline: UsageMeasurement? = UsageMeasurement(defaults: store, existingInstallation: false, send: {
            original = $0; attempted.fulfill(); return false
        })
        offline!.setConsent(true)
        await fulfillment(of: [attempted], timeout: 3)
        // Recreate the controller without changing the user's persisted consent.
        let retried = expectation(description: "retry")
        let restart = UsageMeasurement(defaults: store, existingInstallation: true, send: {
            XCTAssertEqual($0, original); retried.fulfill(); return true
        })
        restart.begin()
        await fulfillment(of: [retried], timeout: 3)
        offline!.setConsent(false); offline = nil; restart.setConsent(false)
    }

    func testWithdrawalClearsQueueAndLateResponseCannotRestoreIt() async {
        let store = defaults()
        let entered = expectation(description: "in flight")
        let usage = UsageMeasurement(defaults: store, existingInstallation: false, send: { _ in
            entered.fulfill()
            try? await Task.sleep(nanoseconds: 50_000_000)
            return true
        })
        usage.setConsent(true)
        await fulfillment(of: [entered], timeout: 3)
        usage.setConsent(false)
        usage.record(.firstExport)
        try? await Task.sleep(nanoseconds: 80_000_000)
        let object = try! JSONSerialization.jsonObject(with: store.data(forKey: UsageMeasurement.storageKey)!) as! [String: Any]
        XCTAssertEqual((object["pending"] as! [Any]).count, 0)
        XCTAssertEqual(object["consent"] as? Bool, false)
    }
}
