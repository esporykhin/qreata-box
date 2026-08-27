import CryptoKit
import Licensing
import XCTest
@testable import QreataApp

@MainActor
final class LicenseControllerTests: XCTestCase {
    private var tempDirectory: URL!
    private var privateKey: Curve25519.Signing.PrivateKey!
    private var publicKey: Curve25519.Signing.PublicKey!

    override func setUp() {
        super.setUp()
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LicenseControllerTests-\(UUID().uuidString)")
        privateKey = Curve25519.Signing.PrivateKey()
        publicKey = privateKey.publicKey
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDirectory)
        super.tearDown()
    }

    private func makeController(now: @escaping () -> Date = Date.init) -> LicenseController {
        let store = LicenseStore(directory: tempDirectory, publicKey: publicKey, now: now)
        return LicenseController(store: store)
    }

    private func validKey(email: String = "user@example.com") throws -> String {
        let payload = LicensePayload(email: email, issuedAt: "2026-08-20T00:00:00Z")
        return try LicenseKey.encode(payload, privateKey: privateKey)
    }

    func testInitialStateIsTrialAndActionsAllowed() {
        let fixedNow = Date(timeIntervalSince1970: 1_000_000)
        let controller = makeController(now: { fixedNow })

        XCTAssertEqual(controller.state, .trial(daysLeft: 7))
        XCTAssertTrue(controller.isActionAllowed)
        XCTAssertEqual(controller.trialBadgeText, "Триал: осталось 7 дн.")
    }

    func testExpiredTrialBlocksActionsAndShowsExpiredBadge() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var now = start
        let controller = makeController(now: { now })
        _ = controller.state // establish trial anchor

        now = start.addingTimeInterval(8 * 86400)
        controller.refresh()

        XCTAssertEqual(controller.state, .expired)
        XCTAssertFalse(controller.isActionAllowed)
        XCTAssertEqual(controller.trialBadgeText, "Триал истёк")
    }

    func testActivateWithValidKeyFlipsToLicensedAndBadgeIsNil() throws {
        let fixedNow = Date(timeIntervalSince1970: 1_000_000)
        let controller = makeController(now: { fixedNow })
        let key = try validKey(email: "user@example.com")

        let errorMessage = controller.activate(key: key)

        XCTAssertNil(errorMessage)
        XCTAssertEqual(controller.state, .licensed(email: "user@example.com"))
        XCTAssertTrue(controller.isActionAllowed)
        XCTAssertNil(controller.trialBadgeText)
    }

    func testActivateWithBadKeyReturnsRussianErrorAndLeavesStateUnchanged() {
        let fixedNow = Date(timeIntervalSince1970: 1_000_000)
        let controller = makeController(now: { fixedNow })
        _ = controller.state

        let errorMessage = controller.activate(key: "garbage")

        XCTAssertEqual(errorMessage, "Ключ не распознан. Проверьте, что скопировали его целиком.")
        XCTAssertEqual(controller.state, .trial(daysLeft: 7))
    }

    func testActivateWithBadSignatureReturnsSignatureError() throws {
        let fixedNow = Date(timeIntervalSince1970: 1_000_000)
        let controller = makeController(now: { fixedNow })
        let otherPrivateKey = Curve25519.Signing.PrivateKey()
        let payload = LicensePayload(email: "user@example.com", issuedAt: "2026-08-20T00:00:00Z")
        let key = try LicenseKey.encode(payload, privateKey: otherPrivateKey)

        let errorMessage = controller.activate(key: key)

        XCTAssertEqual(errorMessage, "Подпись ключа неверна.")
    }

    func testActivateWithWrongProductReturnsUnsupportedMessage() throws {
        let fixedNow = Date(timeIntervalSince1970: 1_000_000)
        let controller = makeController(now: { fixedNow })
        let payload = LicensePayload(product: "other-product", email: "user@example.com", issuedAt: "2026-08-20T00:00:00Z")
        let key = try LicenseKey.encode(payload, privateKey: privateKey)

        let errorMessage = controller.activate(key: key)

        XCTAssertEqual(errorMessage, "Этот ключ не подходит для данной версии Qreata.")
    }

    func testDeactivateReturnsToTrialState() throws {
        let fixedNow = Date(timeIntervalSince1970: 1_000_000)
        let controller = makeController(now: { fixedNow })
        let key = try validKey()
        _ = controller.activate(key: key)
        XCTAssertEqual(controller.state, .licensed(email: "user@example.com"))

        controller.deactivate()

        XCTAssertEqual(controller.state, .trial(daysLeft: 7))
        XCTAssertTrue(controller.isActionAllowed)
    }

    func testGateAllowedReReadsStoreSoMidSessionExpiryClosesTheGateImmediately() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var now = start
        let controller = makeController(now: { now })
        XCTAssertTrue(controller.gateAllowed(), "trial just started — gate should be open")

        // Advance the injected clock past trial expiry without calling `refresh()` first —
        // simulates a trial expiring while the app sits open with a stale `.trial` state
        // still cached from before. `gateAllowed()` alone (no separate `refresh()` call)
        // must still catch it, since that's the whole point of the method.
        now = start.addingTimeInterval(8 * 86400)

        XCTAssertFalse(controller.gateAllowed(), "gateAllowed() should re-read the store and close the gate")
        XCTAssertEqual(controller.state, .expired)
    }

    func testMaskedStoredKeyReflectsActivatedKey() throws {
        let fixedNow = Date(timeIntervalSince1970: 1_000_000)
        let controller = makeController(now: { fixedNow })
        XCTAssertNil(controller.maskedStoredKey())

        let key = try validKey()
        _ = controller.activate(key: key)

        XCTAssertNotNil(controller.maskedStoredKey())
    }
}
