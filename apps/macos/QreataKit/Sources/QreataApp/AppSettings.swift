import Foundation

/// Persisted app-wide preferences. Pure `UserDefaults` facade — no other state, no I/O
/// beyond `UserDefaults` itself — so tests inject an isolated `UserDefaults(suiteName:)`
/// instead of touching `.standard`.
public final class AppSettings {
    private enum Key {
        static let recordingsDirectory = "settings.recordingsDirectory"
        static let countdownSeconds = "settings.countdownSeconds"
        static let googleClientID = "settings.googleClientID"
        static let googleClientSecret = "settings.googleClientSecret"
    }

    /// Countdown values the "Отсчёт перед записью" picker offers. Anything else stored
    /// under `Key.countdownSeconds` (a stale/tampered default, a future build that once
    /// allowed a different value) reads back as `0` rather than propagating garbage into
    /// the recording countdown.
    private static let allowedCountdownSeconds: Set<Int> = [0, 3, 5]

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// User-chosen override for where recordings are written. `nil` means "use
    /// `RecorderViewModel.defaultProjectDirectory`" — stored as a plain path string
    /// (bookmark-free: this app already only ever touches paths the user owns directly,
    /// so there's no sandboxed-security-scope bookmark to maintain).
    public var recordingsDirectory: URL? {
        get {
            defaults.string(forKey: Key.recordingsDirectory).map(URL.init(fileURLWithPath:))
        }
        set {
            defaults.set(newValue?.path, forKey: Key.recordingsDirectory)
        }
    }

    /// Seconds of on-screen countdown before a recording starts. Only `{0, 3, 5}` are
    /// valid (`0` = no countdown); any other stored value — including whatever
    /// `UserDefaults` returns for a key that was never set — reads back as `0`.
    public var countdownSeconds: Int {
        get {
            let value = defaults.integer(forKey: Key.countdownSeconds)
            return Self.allowedCountdownSeconds.contains(value) ? value : 0
        }
        set {
            defaults.set(newValue, forKey: Key.countdownSeconds)
        }
    }

    /// The directory recordings actually land in: `recordingsDirectory` if the user set
    /// one, otherwise `RecorderViewModel.defaultProjectDirectory`.
    public var effectiveRecordingsDirectory: URL {
        recordingsDirectory ?? RecorderViewModel.defaultProjectDirectory
    }

    /// User-supplied Google OAuth Client ID (Аккаунты settings tab), overriding the
    /// bundled `QreataGoogleClientID` Info.plist value. Trimmed of whitespace; an
    /// empty/whitespace-only string reads back and stores as `nil` so `AppDelegate`'s
    /// `clientIDProvider` can fall through to the bundled default with a single `??`.
    public var googleClientID: String? {
        get {
            let stored = defaults.string(forKey: Key.googleClientID)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (stored?.isEmpty ?? true) ? nil : stored
        }
        set {
            let trimmed = newValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let trimmed, !trimmed.isEmpty {
                defaults.set(trimmed, forKey: Key.googleClientID)
            } else {
                defaults.removeObject(forKey: Key.googleClientID)
            }
        }
    }

    /// User-supplied Google OAuth Client Secret (Аккаунты settings tab), overriding the
    /// bundled `QreataGoogleClientSecret` Info.plist value. Google requires this in the
    /// token/refresh request bodies for "Desktop app" OAuth clients even though PKCE is
    /// used — see docs/macos-google-drive-setup.md §3. Same trim/empty-as-nil semantics
    /// as `googleClientID`.
    public var googleClientSecret: String? {
        get {
            let stored = defaults.string(forKey: Key.googleClientSecret)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (stored?.isEmpty ?? true) ? nil : stored
        }
        set {
            let trimmed = newValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let trimmed, !trimmed.isEmpty {
                defaults.set(trimmed, forKey: Key.googleClientSecret)
            } else {
                defaults.removeObject(forKey: Key.googleClientSecret)
            }
        }
    }
}

/// Settings-window tabs — `CaseIterable` so `SettingsView`'s `TabView` can enumerate tabs
/// without listing them by hand, ready for wave 3's `.accounts`.
enum SettingsTab: String, CaseIterable {
    case general
    case accounts
    case license
}
