import CryptoKit
import Foundation

/// The signed payload embedded in a license key.
public struct LicensePayload: Codable, Equatable {
    public var v: Int
    public var product: String
    public var email: String
    public var issuedAt: String

    public init(v: Int = 1, product: String = "qreata-macos", email: String, issuedAt: String) {
        self.v = v
        self.product = product
        self.email = email
        self.issuedAt = issuedAt
    }
}

/// Errors thrown while decoding or verifying a license key.
public enum LicenseError: Error, Equatable {
    case malformed
    case badSignature
    case wrongProduct
    case unsupportedVersion
}

/// Encodes and verifies license keys: `base64url(payload JSON)` + `.` + `base64url(Ed25519 signature)`.
public enum LicenseKey {
    private static let supportedVersion = 1
    private static let expectedProduct = "qreata-macos"

    /// Encodes `payload` as JSON, signs it with `privateKey`, and returns the license key string.
    public static func encode(_ payload: LicensePayload, privateKey: Curve25519.Signing.PrivateKey) throws -> String {
        let payloadData = try JSONEncoder().encode(payload)
        let signature = try privateKey.signature(for: payloadData)
        return base64URLEncode(payloadData) + "." + base64URLEncode(signature)
    }

    /// Parses and verifies `key` against `publicKey`; throws `LicenseError` on any failure.
    public static func verify(_ key: String, publicKey: Curve25519.Signing.PublicKey) throws -> LicensePayload {
        let parts = key.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2,
              let payloadData = base64URLDecode(String(parts[0])),
              let signatureData = base64URLDecode(String(parts[1])) else {
            throw LicenseError.malformed
        }

        guard publicKey.isValidSignature(signatureData, for: payloadData) else {
            throw LicenseError.badSignature
        }

        guard let payload = try? JSONDecoder().decode(LicensePayload.self, from: payloadData) else {
            throw LicenseError.malformed
        }

        guard payload.v == supportedVersion else {
            throw LicenseError.unsupportedVersion
        }

        guard payload.product == expectedProduct else {
            throw LicenseError.wrongProduct
        }

        return payload
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func base64URLDecode(_ string: String) -> Data? {
        var base64 = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        return Data(base64Encoded: base64)
    }
}
