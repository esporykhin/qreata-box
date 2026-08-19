import Foundation

/// The current licensing state of the app.
public enum LicenseState: Equatable {
    case trial(daysLeft: Int)
    case expired
    case licensed(email: String)
}

/// Computes trial state from persisted anchors and an injected clock.
public enum TrialMath {
    public static let trialDays = 7

    /// `firstLaunch`/`lastSeen` are persisted; `now` is injected. Clock rollback
    /// (`now < lastSeen`) counts as if `now == lastSeen`.
    /// Returns `.trial(daysLeft: 7...1)` or `.expired`.
    public static func state(firstLaunch: Date, lastSeen: Date, now: Date) -> LicenseState {
        let effectiveNow = max(now, lastSeen)
        let elapsedDays = effectiveNow.timeIntervalSince(firstLaunch) / 86400
        let daysLeft = trialDays - Int(floor(elapsedDays))
        guard daysLeft > 0 else {
            return .expired
        }
        return .trial(daysLeft: daysLeft)
    }
}
