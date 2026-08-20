import Foundation
import Security

/// Live `TokenStoring` conformance: persists `StoredTokens` as JSON in a single
/// `kSecClassGenericPassword` Keychain item (service `ru.qreata.google-drive`).
///
/// Thin and untested by design (per the SDD ledger's ruling for live loopback/Keychain
/// pieces) — `GoogleDriveController` is tested against an in-memory fake instead.
public final class KeychainTokenStore: TokenStoring {
    private static let service = "ru.qreata.google-drive"
    private static let account = "default"

    public init() {}

    public func save(_ tokens: StoredTokens) throws {
        let data = try JSONEncoder().encode(tokens)
        // One item per service/account: delete any existing entry first so this is a
        // clean upsert rather than an add-that-fails-on-duplicate.
        SecItemDelete(Self.query() as CFDictionary)

        var attributes = Self.query()
        attributes[kSecValueData as String] = data
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainTokenStoreError.unhandled(status)
        }
    }

    public func load() -> StoredTokens? {
        var query = Self.query()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(StoredTokens.self, from: data)
    }

    public func delete() {
        SecItemDelete(Self.query() as CFDictionary)
    }

    private static func query() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }
}

enum KeychainTokenStoreError: Error {
    case unhandled(OSStatus)
}
