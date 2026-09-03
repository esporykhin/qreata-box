import CryptoKit
import XCTest
@testable import Licensing

final class LicenseKeyTests: XCTestCase {
    private func makePayload(email: String = "user@example.com") -> LicensePayload {
        LicensePayload(email: email, issuedAt: "2026-08-20T00:00:00Z")
    }

    func testRoundTripEncodeVerifyReturnsPayload() throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        let payload = makePayload()
        let key = try LicenseKey.encode(payload, privateKey: privateKey)

        let verified = try LicenseKey.verify(key, publicKey: privateKey.publicKey)

        XCTAssertEqual(verified, payload)
    }

    func testTamperedPayloadFailsVerification() throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        let key = try LicenseKey.encode(makePayload(), privateKey: privateKey)

        var parts = key.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        var payloadPart = parts[0]
        let flippedIndex = payloadPart.index(payloadPart.startIndex, offsetBy: 0)
        let flippedChar: Character = payloadPart[flippedIndex] == "A" ? "B" : "A"
        payloadPart.replaceSubrange(flippedIndex...flippedIndex, with: String(flippedChar))
        parts[0] = payloadPart
        let tamperedKey = parts.joined(separator: ".")

        XCTAssertThrowsError(try LicenseKey.verify(tamperedKey, publicKey: privateKey.publicKey)) { error in
            XCTAssertTrue(error as? LicenseError == .badSignature || error as? LicenseError == .malformed)
        }
    }

    func testKeySignedByDifferentPrivateKeyFailsWithBadSignature() throws {
        let signerKey = Curve25519.Signing.PrivateKey()
        let otherKey = Curve25519.Signing.PrivateKey()
        let key = try LicenseKey.encode(makePayload(), privateKey: signerKey)

        XCTAssertThrowsError(try LicenseKey.verify(key, publicKey: otherKey.publicKey)) { error in
            XCTAssertEqual(error as? LicenseError, .badSignature)
        }
    }

    func testWrongProductThrowsWrongProduct() throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        let payload = LicensePayload(product: "other", email: "user@example.com", issuedAt: "2026-08-20T00:00:00Z")
        let key = try LicenseKey.encode(payload, privateKey: privateKey)

        XCTAssertThrowsError(try LicenseKey.verify(key, publicKey: privateKey.publicKey)) { error in
            XCTAssertEqual(error as? LicenseError, .wrongProduct)
        }
    }

    func testUnsupportedVersionThrowsUnsupportedVersion() throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        let payload = LicensePayload(v: 2, email: "user@example.com", issuedAt: "2026-08-20T00:00:00Z")
        let key = try LicenseKey.encode(payload, privateKey: privateKey)

        XCTAssertThrowsError(try LicenseKey.verify(key, publicKey: privateKey.publicKey)) { error in
            XCTAssertEqual(error as? LicenseError, .unsupportedVersion)
        }
    }

    func testGarbageStringThrowsMalformed() {
        let privateKey = Curve25519.Signing.PrivateKey()

        XCTAssertThrowsError(try LicenseKey.verify("не ключ", publicKey: privateKey.publicKey)) { error in
            XCTAssertEqual(error as? LicenseError, .malformed)
        }
    }

    func testMissingSeparatorThrowsMalformed() {
        let privateKey = Curve25519.Signing.PrivateKey()

        XCTAssertThrowsError(try LicenseKey.verify("noseparatorhere", publicKey: privateKey.publicKey)) { error in
            XCTAssertEqual(error as? LicenseError, .malformed)
        }
    }

    func testActivationReceiptIsBoundToLicenseAndDevice() throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        let license = try LicenseKey.encode(LicensePayload(email: "user@example.com", issuedAt: "2026-09-03T00:00:00Z", plan: "personal", deviceLimit: 3), privateKey: privateKey)
        let deviceID = UUID().uuidString.lowercased()
        let payload = ActivationPayload(v: 1, product: "qreata-activation", licenseFingerprint: LicenseKey.sha256Hex(license), deviceHash: LicenseKey.sha256Hex(deviceID), activatedAt: "2026-09-03T00:00:01Z")
        let data = try JSONEncoder().encode(payload)
        let signature = try privateKey.signature(for: data)
        let receipt = data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") + "." + signature.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")

        XCTAssertNoThrow(try LicenseKey.verifyActivation(receipt, licenseKey: license, deviceID: deviceID, publicKey: privateKey.publicKey))
        XCTAssertThrowsError(try LicenseKey.verifyActivation(receipt, licenseKey: license, deviceID: UUID().uuidString, publicKey: privateKey.publicKey)) { error in
            XCTAssertEqual(error as? LicenseError, .wrongDevice)
        }
    }
}
