import Foundation
import Licensing

/// UI-facing wrapper around `LicenseStore`: exposes `LicenseState` as `@Published` so
/// SwiftUI views observe it directly, maps `LicenseError` to the Russian strings shown in
/// `LicenseSheetView`, and derives `isActionAllowed`/`trialBadgeText` so views never touch
/// `LicenseStore`/`LicenseError` themselves.
@MainActor
public final class LicenseController: ObservableObject {
    @Published public private(set) var state: LicenseState

    private let store: LicenseStore
    private let activationClient: LicenseActivationClient

    /// Test/DI entry point — pass a `LicenseStore` pointed at a temp directory with a
    /// runtime-generated keypair.
    public init(store: LicenseStore) {
        self.store = store
        self.activationClient = LicenseActivationClient()
        self.state = store.currentState()
    }

    init(store: LicenseStore, activationClient: LicenseActivationClient) {
        self.store = store
        self.activationClient = activationClient
        self.state = store.currentState()
    }

    /// Production convenience: `~/Library/Application Support/Qreata` + the app's embedded
    /// production public key.
    public convenience init() {
        let supportDirectory = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Qreata", isDirectory: true)
        self.init(store: LicenseStore(directory: supportDirectory, publicKey: ProductionLicense.publicKey))
    }

    /// Re-reads state from disk — call after activation/deactivation elsewhere, or whenever
    /// a sheet reappears, so the badge/gating reflect the latest trial/license status.
    public func refresh() {
        state = store.currentState()
    }

    /// Verifies and persists `key`. Returns a Russian error message on failure, `nil` on
    /// success (after which `state` has already been refreshed to `.licensed`).
    @discardableResult
    public func activate(key: String) -> String? {
        do {
            _ = try store.activate(key: key)
            refresh()
            return nil
        } catch let error as LicenseError {
            return Self.message(for: error)
        } catch {
            return Self.message(for: .malformed)
        }
    }

    public func activateOnline(key: String) async -> String? {
        do {
            let deviceID = DeviceIdentity.current()
            let response = try await activationClient.activate(key: key, deviceID: deviceID)
            _ = try store.activate(key: response.license, receipt: response.receipt, deviceID: deviceID, providerKey: key)
            refresh()
            return nil
        } catch let error as LicenseActivationClientError {
            return Self.message(for: error)
        } catch let error as LicenseError {
            return Self.message(for: error)
        } catch {
            return QreataL10n.tr("license.activationUnavailable")
        }
    }

    /// Removes the stored license key and refreshes `state` back to trial/expired.
    public func deactivate() {
        let key = store.deactivationKey()
        let deviceID = DeviceIdentity.current()
        if let key { Task { await activationClient.deactivate(key: key, deviceID: deviceID) } }
        try? store.deactivate()
        refresh()
    }

    /// The stored raw key, masked for display — `nil` if none is stored.
    public func maskedStoredKey() -> String? {
        store.maskedStoredKey()
    }

    /// `false` only once the trial has expired with no active license — gates «Записать»
    /// and export starts. Editing an already-open project is never gated.
    public var isActionAllowed: Bool {
        if case .expired = state { return false }
        return true
    }

    /// Re-reads the store, then returns `isActionAllowed` — call this at every gate site
    /// (record button, empty-state CTA, export tap) instead of the cached `isActionAllowed`,
    /// so a trial that expires mid-session closes the gate immediately rather than waiting
    /// for the next sheet appearance or activate/deactivate call. The store read is a cheap
    /// file stat, safe to do on every tap.
    public func gateAllowed() -> Bool {
        refresh()
        return isActionAllowed
    }

    /// «Триал: N дн.» while trialing, «Триал истёк» once expired, `nil` once licensed (the
    /// trial pill hides itself).
    public var trialBadgeText: String? {
        switch state {
        case .trial(let daysLeft):
            return QreataL10n.format("settings.trialDays", daysLeft)
        case .expired:
            return QreataL10n.tr("settings.trialExpired")
        case .licensed:
            return nil
        }
    }

    private static func message(for error: LicenseError) -> String {
        switch error {
        case .malformed:
            return QreataL10n.tr("license.invalidKey")
        case .badSignature:
            return QreataL10n.tr("license.invalidSignature")
        case .wrongProduct, .unsupportedVersion, .wrongDevice, .activationRequired:
            return QreataL10n.tr("license.wrongVersion")
        }
    }

    private static func message(for error: LicenseActivationClientError) -> String {
        switch error {
        case .invalidResponse:
            return QreataL10n.tr("license.activationUnavailable")
        case .rejected(let message):
            return message
        }
    }
}
