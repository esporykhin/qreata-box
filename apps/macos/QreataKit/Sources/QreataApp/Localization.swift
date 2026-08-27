import Foundation
import Recorder

/// Stable localization boundary for the app UI.
///
/// The app follows the macOS preferred language list. There is intentionally no
/// in-app language singleton: adding a language is a resource-only change (an
/// additional `<language>.lproj/Localizable.strings` directory), while all UI code
/// continues to use the stable semantic keys below. Packaged apps load the copied
/// resource bundle from Contents/Resources; Bundle.module is only the test/dev fallback.
enum QreataL10n {
    static let languageDidChangeNotification = Notification.Name("QreataLanguageDidChangeNotification")

    private static let localizationBundle: Bundle = {
        if let resourceURL = Bundle.main.resourceURL?.appendingPathComponent("QreataKit_QreataApp.bundle"),
           let bundle = Bundle(url: resourceURL) {
            return bundle
        }
        return Bundle.module
    }()

    static func tr(_ key: String) -> String {
        if let locale = AppSettings().appLanguage.locale {
            return tr(key, locale: locale)
        }
        return localizationBundle.localizedString(forKey: key, value: key, table: "Localizable")
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: tr(key), locale: AppSettings().appLanguage.locale ?? Locale.current, arguments: arguments)
    }

    /// Test/support lookup for a known language without changing the process language.
    /// Production UI should use `tr`, which follows macOS preferences automatically.
    static func tr(_ key: String, locale: Locale) -> String {
        let language = locale.language.languageCode?.identifier ?? locale.identifier
        // Resolve the language directory explicitly instead of relying on the process
        // locale. This keeps previews/tests deterministic and makes adding another
        // language a resource-only change. Unknown languages fall back to the package's
        // default (English), then to the semantic key when that key is absent.
        let bundles = [language, "en"].compactMap { language in
            localizationBundle.path(forResource: language, ofType: "lproj")
                .flatMap(Bundle.init(path:))
        }
        for bundle in bundles {
            let value = bundle.localizedString(forKey: key, value: nil, table: "Localizable")
            if value != key { return value }
        }
        return key
    }
}

public enum AppLanguage: String, CaseIterable, Codable, Equatable, Sendable {
    case system
    case english
    case russian

    var locale: Locale? {
        switch self {
        case .system:
            return nil
        case .english:
            return Locale(identifier: "en")
        case .russian:
            return Locale(identifier: "ru")
        }
    }

    var title: String {
        switch self {
        case .system:
            return QreataL10n.tr("settings.languageSystem")
        case .english:
            return "English"
        case .russian:
            return "Русский"
        }
    }
}

/// Maps recorder-domain source errors to stable UI keys. The Recorder target purposely has
/// no user-facing language strings, so RU/EN (and future languages) remain resource-only.
enum CaptureTargetErrorMessage {
    static func text(_ error: CaptureTargetError, locale: Locale? = nil) -> String {
        let key: String
        switch error {
        case .targetNotFound(.display): key = "recording.captureTarget.displayMissing"
        case .targetNotFound(.window): key = "recording.captureTarget.windowMissing"
        case .targetNotFound(.application): key = "recording.captureTarget.applicationMissing"
        case .targetNotFound(.area): key = "recording.captureTarget.areaMissing"
        case .targetExcludedByPrivacy: key = "recording.captureTarget.excluded"
        case .ownApplicationCannotBeCaptured: key = "recording.captureTarget.ownApplication"
        case .applicationHasNoCaptureCanvas: key = "recording.captureTarget.applicationNoCanvas"
        case .applicationSpansMultipleDisplays: key = "recording.captureTarget.applicationMultipleDisplays"
        case .invalidDisplayGeometry: key = "recording.captureTarget.invalidGeometry"
        case .invalidNormalizedRect: key = "recording.captureTarget.invalidArea"
        case .invalidWindowIdentity, .invalidApplicationIdentity: key = "recording.captureTarget.invalidIdentity"
        case .catalogUnavailable: key = "recording.captureTarget.catalogUnavailable"
        }
        if let locale { return QreataL10n.tr(key, locale: locale) }
        return QreataL10n.tr(key)
    }
}
