import CryptoKit
import Foundation

/// Testable core logic behind the `qreata-license` CLI. `main.swift` is a thin argv shim
/// around these functions so the CLI behavior can be exercised without spawning a process.
public enum LicenseCLICore {
    /// Generates a new Ed25519 keypair for signing license keys.
    /// - Returns: raw-representation base64 strings for the private and public keys.
    public static func generateKeypair() -> (privateKey: String, publicKey: String) {
        let privateKey = Curve25519.Signing.PrivateKey()
        return (
            privateKey: privateKey.rawRepresentation.base64EncodedString(),
            publicKey: privateKey.publicKey.rawRepresentation.base64EncodedString()
        )
    }

    /// Issues a license key for `email`, signed with the private key encoded in `privateKeyBase64`.
    public static func issue(email: String, privateKeyBase64: String, now: Date) throws -> String {
        guard let privateKeyData = Data(base64Encoded: privateKeyBase64) else {
            throw LicenseError.malformed
        }
        let privateKey = try Curve25519.Signing.PrivateKey(rawRepresentation: privateKeyData)

        let formatter = ISO8601DateFormatter()
        let payload = LicensePayload(email: email, issuedAt: formatter.string(from: now))
        return try LicenseKey.encode(payload, privateKey: privateKey)
    }

    /// Verifies `key` against the public key encoded in `publicKeyBase64` and returns its payload.
    public static func verify(key: String, publicKeyBase64: String) throws -> LicensePayload {
        guard let publicKeyData = Data(base64Encoded: publicKeyBase64) else {
            throw LicenseError.malformed
        }
        let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: publicKeyData)
        return try LicenseKey.verify(key, publicKey: publicKey)
    }
}
