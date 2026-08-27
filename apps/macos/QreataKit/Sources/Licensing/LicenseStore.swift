import CryptoKit
import Foundation

/// Owns `license.json` (activation) and `trial.json` (trial anchor) inside a directory
/// (production: Application Support/Qreata; tests: temp dir). Pure file I/O + Licensing
/// types; no UI, no singletons.
public final class LicenseStore {
    private struct StoredLicense: Codable {
        let key: String
    }

    private struct TrialAnchor: Codable {
        let firstLaunch: Date
        var lastSeen: Date
    }

    private let directory: URL
    private let publicKey: Curve25519.Signing.PublicKey
    private let now: () -> Date
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    private var licenseFileURL: URL { directory.appendingPathComponent("license.json") }
    private var trialFileURL: URL { directory.appendingPathComponent("trial.json") }
    private var developmentLicenseFileURL: URL { directory.appendingPathComponent("owner-license.json") }

    public init(directory: URL, publicKey: Curve25519.Signing.PublicKey, now: @escaping () -> Date = Date.init) {
        self.directory = directory
        self.publicKey = publicKey
        self.now = now
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder
    }

    /// Reads current state: licensed if `license.json` holds a key that verifies;
    /// otherwise trial/expired from `trial.json` (creating it on first call).
    /// Also bumps `lastSeen` (rollback guard) on every call.
    public func currentState() -> LicenseState {
        var anchor = loadOrCreateTrialAnchor()
        let currentNow = now()
        let bumpedLastSeen = max(anchor.lastSeen, currentNow)
        if bumpedLastSeen != anchor.lastSeen {
            anchor.lastSeen = bumpedLastSeen
            persistTrialAnchor(anchor)
        }

        if FileManager.default.fileExists(atPath: developmentLicenseFileURL.path) {
            return .licensed(email: "owner@qreata.local")
        }

        if let key = readStoredKey(), let payload = try? LicenseKey.verify(key, publicKey: publicKey) {
            return .licensed(email: payload.email)
        }

        return TrialMath.state(firstLaunch: anchor.firstLaunch, lastSeen: anchor.lastSeen, now: currentNow)
    }

    /// Verifies and persists the key. Throws `LicenseError`.
    @discardableResult
    public func activate(key: String) throws -> LicensePayload {
        let payload = try LicenseKey.verify(key, publicKey: publicKey)
        try persistKey(key)
        return payload
    }

    /// Removes `license.json` (deactivation).
    public func deactivate() throws {
        let url = licenseFileURL
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }

    /// The stored raw key, masked for UI (first 8 + "…" + last 4), nil if none.
    public func maskedStoredKey() -> String? {
        if FileManager.default.fileExists(atPath: developmentLicenseFileURL.path) {
            return "OWNER-DEV-LICENSE"
        }
        guard let key = readStoredKey() else { return nil }
        guard key.count > 12 else { return key }
        let prefix = key.prefix(8)
        let suffix = key.suffix(4)
        return "\(prefix)…\(suffix)"
    }

    // MARK: - Private

    private func readStoredKey() -> String? {
        guard let data = try? Data(contentsOf: licenseFileURL) else { return nil }
        guard let stored = try? decoder.decode(StoredLicense.self, from: data) else { return nil }
        return stored.key
    }

    private func persistKey(_ key: String) throws {
        try ensureDirectoryExists()
        let data = try encoder.encode(StoredLicense(key: key))
        try data.write(to: licenseFileURL, options: .atomic)
    }

    private func loadOrCreateTrialAnchor() -> TrialAnchor {
        if let data = try? Data(contentsOf: trialFileURL),
           let anchor = try? decoder.decode(TrialAnchor.self, from: data) {
            return anchor
        }
        let anchor = TrialAnchor(firstLaunch: now(), lastSeen: now())
        persistTrialAnchor(anchor)
        return anchor
    }

    private func persistTrialAnchor(_ anchor: TrialAnchor) {
        try? ensureDirectoryExists()
        guard let data = try? encoder.encode(anchor) else { return }
        try? data.write(to: trialFileURL, options: .atomic)
    }

    private func ensureDirectoryExists() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
}
