import Foundation
import Recorder

/// Persisted app-wide preferences. Pure `UserDefaults` facade — no other state, no I/O
/// beyond `UserDefaults` itself — so tests inject an isolated `UserDefaults(suiteName:)`
/// instead of touching `.standard`.
public final class AppSettings {
    private enum Key {
        static let recordingsDirectory = "settings.recordingsDirectory"
        static let countdownSeconds = "settings.countdownSeconds"
        static let captureTarget = "settings.captureTarget.v1"
        static let capturePrivacyPolicy = "settings.capturePrivacyPolicy.v1"
        static let appLanguage = "settings.appLanguage.v1"
        static let focusReminderEnabled = "settings.focusReminderEnabled.v1"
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

    /// Codable rather than a handful of mode-specific defaults, so adding a source kind or
    /// privacy field remains a schema evolution rather than a settings migration maze.
    /// Decode failure deliberately returns nil (legacy/default mode); it never invents a
    /// replacement for an explicit source identity.
    public var captureTarget: CaptureTarget? {
        get { decode(CaptureTarget.self, key: Key.captureTarget) }
        set { encode(newValue, key: Key.captureTarget) }
    }

    public var capturePrivacyPolicy: CapturePrivacyPolicy {
        get { decode(CapturePrivacyPolicy.self, key: Key.capturePrivacyPolicy) ?? .init() }
        set { encode(newValue, key: Key.capturePrivacyPolicy) }
    }

    public var appLanguage: AppLanguage {
        get {
            defaults.string(forKey: Key.appLanguage).flatMap(AppLanguage.init(rawValue:)) ?? .system
        }
        set {
            defaults.set(newValue.rawValue, forKey: Key.appLanguage)
        }
    }

    /// A non-blocking preflight reminder to enable a Focus mode before recording. The
    /// default is on, but unlike `bool(forKey:)` an absent key must not read as false.
    public var focusReminderEnabled: Bool {
        get {
            defaults.object(forKey: Key.focusReminderEnabled) == nil
                ? true : defaults.bool(forKey: Key.focusReminderEnabled)
        }
        set { defaults.set(newValue, forKey: Key.focusReminderEnabled) }
    }

    /// The directory recordings actually land in: `recordingsDirectory` if the user set
    /// one, otherwise `RecorderViewModel.defaultProjectDirectory`.
    public var effectiveRecordingsDirectory: URL {
        recordingsDirectory ?? RecorderViewModel.defaultProjectDirectory
    }

    private func decode<Value: Decodable>(_ type: Value.Type, key: String) -> Value? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    private func encode<Value: Encodable>(_ value: Value?, key: String) {
        guard let value else { defaults.removeObject(forKey: key); return }
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }
}
