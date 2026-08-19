import CryptoKit
import XCTest
@testable import Licensing

final class LicenseCLICoreTests: XCTestCase {
    func testGeneratedKeypairStringsDecodeToWorkingKeys() throws {
        let keypair = LicenseCLICore.generateKeypair()

        let key = try LicenseCLICore.issue(
            email: "user@example.com",
            privateKeyBase64: keypair.privateKey,
            now: Date(timeIntervalSince1970: 1_755_648_000)
        )

        let payload = try LicenseCLICore.verify(key: key, publicKeyBase64: keypair.publicKey)

        XCTAssertEqual(payload.email, "user@example.com")
        XCTAssertEqual(payload.product, "qreata-macos")
    }

    func testIssueProducesKeyWithMatchingEmailAndProduct() throws {
        let keypair = LicenseCLICore.generateKeypair()
        let now = Date(timeIntervalSince1970: 1_755_648_000)

        let key = try LicenseCLICore.issue(email: "buyer@qreata.ru", privateKeyBase64: keypair.privateKey, now: now)
        let payload = try LicenseCLICore.verify(key: key, publicKeyBase64: keypair.publicKey)

        XCTAssertEqual(payload.email, "buyer@qreata.ru")
        XCTAssertEqual(payload.product, "qreata-macos")
        XCTAssertEqual(payload.v, 1)
    }

    func testVerifyWithWrongPublicKeyThrows() throws {
        let keypair = LicenseCLICore.generateKeypair()
        let otherKeypair = LicenseCLICore.generateKeypair()
        let key = try LicenseCLICore.issue(
            email: "user@example.com",
            privateKeyBase64: keypair.privateKey,
            now: Date(timeIntervalSince1970: 1_755_648_000)
        )

        XCTAssertThrowsError(try LicenseCLICore.verify(key: key, publicKeyBase64: otherKeypair.publicKey)) { error in
            XCTAssertEqual(error as? LicenseError, .badSignature)
        }
    }

    func testIssueWithMalformedPrivateKeyBase64Throws() {
        XCTAssertThrowsError(try LicenseCLICore.issue(
            email: "user@example.com",
            privateKeyBase64: "not-valid-base64!!!",
            now: Date()
        ))
    }
}
