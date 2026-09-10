import CryptoKit
import XCTest
@testable import Licensing

final class LicenseStoreTests: XCTestCase {
    private var tempDirectory: URL!
    private var publicKey: Curve25519.Signing.PublicKey!
    private var privateKey: Curve25519.Signing.PrivateKey!

    override func setUp() {
        super.setUp()
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LicenseStoreTests-\(UUID().uuidString)")
        privateKey = Curve25519.Signing.PrivateKey()
        publicKey = privateKey.publicKey
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDirectory)
        super.tearDown()
    }

    private func makeStore(now: @escaping () -> Date) -> LicenseStore {
        LicenseStore(directory: tempDirectory, publicKey: publicKey, now: now)
    }

    private func validKey(email: String = "user@example.com") throws -> String {
        let payload = LicensePayload(email: email, issuedAt: "2026-08-20T00:00:00Z")
        return try LicenseKey.encode(payload, privateKey: privateKey)
    }

    private func activationReceipt(for license: String, deviceID: String) throws -> String {
        let payload = ActivationPayload(v: 1, product: "qreata-activation", licenseFingerprint: LicenseKey.sha256Hex(license), deviceHash: LicenseKey.sha256Hex(deviceID), activatedAt: "2026-09-10T00:00:00Z")
        let data = try JSONEncoder().encode(payload)
        let signature = try privateKey.signature(for: data)
        func base64URL(_ value: Data) -> String {
            value.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        return base64URL(data) + "." + base64URL(signature)
    }

    func testFirstCallCreatesTrialAndReturnsSevenDaysLeft() {
        let fixedNow = Date(timeIntervalSince1970: 1_000_000)
        let store = makeStore(now: { fixedNow })

        let state = store.currentState()

        XCTAssertEqual(state, .trial(daysLeft: 7))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempDirectory.appendingPathComponent("trial.json").path))
    }

    func testAdvancingNowEightDaysExpires() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var now = start
        let store = makeStore(now: { now })

        _ = store.currentState()
        now = start.addingTimeInterval(8 * 86400)
        let state = store.currentState()

        XCTAssertEqual(state, .expired)
    }

    func testActivateWithValidKeyReturnsLicensedAndSurvivesRestart() throws {
        let fixedNow = Date(timeIntervalSince1970: 1_000_000)
        let store = makeStore(now: { fixedNow })
        let key = try validKey(email: "user@example.com")

        let payload = try store.activate(key: key)
        XCTAssertEqual(payload.email, "user@example.com")
        XCTAssertEqual(store.currentState(), .licensed(email: "user@example.com"))

        let restarted = makeStore(now: { fixedNow })
        XCTAssertEqual(restarted.currentState(), .licensed(email: "user@example.com"))
    }

    func testActivateWithBadKeyThrowsAndStateUnchanged() throws {
        let fixedNow = Date(timeIntervalSince1970: 1_000_000)
        let store = makeStore(now: { fixedNow })
        _ = store.currentState()

        XCTAssertThrowsError(try store.activate(key: "garbage"))
        XCTAssertEqual(store.currentState(), .trial(daysLeft: 7))
    }

    func testDeactivateReturnsToTrialState() throws {
        let fixedNow = Date(timeIntervalSince1970: 1_000_000)
        let store = makeStore(now: { fixedNow })
        let key = try validKey()
        _ = try store.activate(key: key)
        XCTAssertEqual(store.currentState(), .licensed(email: "user@example.com"))

        try store.deactivate()

        XCTAssertEqual(store.currentState(), .trial(daysLeft: 7))
    }

    func testCorruptLicenseFileFallsBackToTrialWithoutCrashing() throws {
        let fixedNow = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        try Data("not json at all".utf8).write(to: tempDirectory.appendingPathComponent("license.json"))
        let store = makeStore(now: { fixedNow })

        let state = store.currentState()

        XCTAssertEqual(state, .trial(daysLeft: 7))
    }

    func testClockRollbackDoesNotImproveState() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var now = start
        let store = makeStore(now: { now })
        _ = store.currentState() // establishes firstLaunch at `start`

        now = start.addingTimeInterval(5 * 86400)
        let stateAtDayFive = store.currentState()

        now = start.addingTimeInterval(2 * 86400)
        let stateAfterRollback = store.currentState()

        XCTAssertEqual(stateAtDayFive, .trial(daysLeft: 2))
        XCTAssertEqual(stateAfterRollback, .trial(daysLeft: 2))
    }

    func testLastSeenBumpsWhileLicensedPreventsTrialResurrection() throws {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var now = start
        let store = makeStore(now: { now })
        _ = store.currentState() // establishes firstLaunch/lastSeen at `start`

        let key = try validKey()
        _ = try store.activate(key: key)

        // Time passes while licensed; currentState() must still bump lastSeen
        // even though it returns .licensed, not .trial.
        now = start.addingTimeInterval(5 * 86400)
        XCTAssertEqual(store.currentState(), .licensed(email: "user@example.com"))

        try store.deactivate()

        // Roll the clock back to before the +5 day advance.
        now = start.addingTimeInterval(2 * 86400)
        let state = store.currentState()

        // lastSeen was bumped to start+5d while licensed, so trial state must be
        // computed from that anchor, not resurrected via the rolled-back clock.
        XCTAssertEqual(state, .trial(daysLeft: 2))
    }

    func testMaskedStoredKeyMasksCorrectly() throws {
        let fixedNow = Date(timeIntervalSince1970: 1_000_000)
        let store = makeStore(now: { fixedNow })
        XCTAssertNil(store.maskedStoredKey())

        let key = try validKey()
        _ = try store.activate(key: key)

        let masked = store.maskedStoredKey()
        XCTAssertNotNil(masked)
        XCTAssertTrue(masked!.hasPrefix(String(key.prefix(8))))
        XCTAssertTrue(masked!.hasSuffix(String(key.suffix(4))))
        XCTAssertTrue(masked!.contains("…"))
    }

    func testProviderKeyIsShownAndUsedForDeactivation() throws {
        let fixedNow = Date(timeIntervalSince1970: 1_000_000)
        let store = makeStore(now: { fixedNow })
        let deviceID = DeviceIdentity.current()
        let license = try LicenseKey.encode(LicensePayload(email: "buyer@example.com", issuedAt: "2026-09-10T00:00:00Z", plan: "personal", deviceLimit: 3), privateKey: privateKey)
        let providerKey = "12345678-abcd-4321-abcd-1234567890ab"

        _ = try store.activate(key: license, receipt: activationReceipt(for: license, deviceID: deviceID), deviceID: deviceID, providerKey: providerKey)

        XCTAssertEqual(store.deactivationKey(), providerKey)
        XCTAssertEqual(store.maskedStoredKey(), "12345678…90ab")
        XCTAssertEqual(store.currentState(), .licensed(email: "buyer@example.com"))
    }

    func testOwnerDevelopmentLicenseMarkerIsPerpetual() throws {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var now = start.addingTimeInterval(365 * 86400)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        try Data("{\"email\":\"owner@qreata.local\"}".utf8)
            .write(to: tempDirectory.appendingPathComponent("owner-license.json"), options: .atomic)
        let store = makeStore(now: { now })

        XCTAssertEqual(store.currentState(), .licensed(email: "owner@qreata.local"))
        XCTAssertEqual(store.maskedStoredKey(), "OWNER-DEV-LICENSE")

        now = start.addingTimeInterval(10_000 * 86400)
        XCTAssertEqual(store.currentState(), .licensed(email: "owner@qreata.local"))
    }
}
