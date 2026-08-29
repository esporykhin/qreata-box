import AppKit
import Licensing
import Recorder
import SwiftUI

/// «Настройки» sidebar screen — a single scrollable page with two section cards, «Общие»
/// (recordings folder + countdown) and «Лицензия» (status, masked key, деактивировать/
/// «Ввести ключ…»), replacing the old `SettingsSheetView` modal (itself replacing the
/// original `TabView`-based `SettingsView`, deleted). Google Drive configuration moved out
/// entirely to `AccountsScreenView` — this screen never shows a Client ID/Secret field.
struct SettingsScreenView: View {
    let settings: AppSettings
    @ObservedObject var licenseController: LicenseController
    var onDirectoryChange: (URL?) -> Void = { _ in }
    var onPrivacyChange: (CapturePrivacyPolicy) -> Void = { _ in }
    var onOpenLicenseSheet: () -> Void = {}

    @State private var recordingsDirectory: URL?
    @State private var countdownSeconds: Int
    @State private var appLanguage: AppLanguage
    @State private var focusReminderEnabled: Bool
    @State private var excludedApplicationBundleIdentifiers: Set<String>
    @State private var captureApplications: [CaptureApplicationSource] = []
    @State private var showDeactivateConfirm = false

    init(settings: AppSettings, licenseController: LicenseController,
         onDirectoryChange: @escaping (URL?) -> Void = { _ in },
         onPrivacyChange: @escaping (CapturePrivacyPolicy) -> Void = { _ in },
         onOpenLicenseSheet: @escaping () -> Void = {}) {
        self.settings = settings
        self.licenseController = licenseController
        self.onDirectoryChange = onDirectoryChange
        self.onPrivacyChange = onPrivacyChange
        self.onOpenLicenseSheet = onOpenLicenseSheet
        _recordingsDirectory = State(initialValue: settings.recordingsDirectory)
        _countdownSeconds = State(initialValue: settings.countdownSeconds)
        _appLanguage = State(initialValue: settings.appLanguage)
        _focusReminderEnabled = State(initialValue: settings.focusReminderEnabled)
        _excludedApplicationBundleIdentifiers = State(
            initialValue: settings.capturePrivacyPolicy.excludedApplicationBundleIdentifiers)
    }

    var body: some View {
        ScreenPageContainer(title: QreataL10n.tr("settings.title")) {
            generalSection
            privacySection
            licenseSection
        }
        .task { await loadCaptureApplications() }
    }

    // MARK: - Общие

    private var generalSection: some View {
        ScreenSectionCard(title: QreataL10n.tr("settings.general")) {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                recordingsDirectoryRow
                Theme.Light.separator
                countdownRow
                Theme.Light.separator
                languageRow
            }
        }
    }

    private var recordingsDirectoryRow: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text(QreataL10n.tr("settings.recordingsFolder"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.Light.textPrimary)
            HStack(spacing: Theme.Spacing.sm) {
                Text(effectiveDirectoryPath)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(Theme.Light.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(QreataL10n.tr("settings.change"), action: chooseDirectory)
                    .buttonStyle(.qreataSecondary)
                    .fixedSize()
                if recordingsDirectory != nil {
                    Button(QreataL10n.tr("settings.reset"), action: resetDirectory)
                        .buttonStyle(.qreataSecondary)
                        .fixedSize()
                }
            }
        }
    }

    private var countdownRow: some View {
        HStack {
            Text(QreataL10n.tr("settings.countdown"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.Light.textPrimary)
            Spacer()
            Picker("", selection: $countdownSeconds) {
                Text(QreataL10n.tr("settings.off")).tag(0)
                Text(QreataL10n.format("settings.seconds", 3)).tag(3)
                Text(QreataL10n.format("settings.seconds", 5)).tag(5)
            }
            .labelsHidden()
            .frame(width: 120)
            .onChange(of: countdownSeconds) { _, newValue in
                settings.countdownSeconds = newValue
            }
        }
    }

    private var languageRow: some View {
        HStack {
            Text(QreataL10n.tr("settings.language"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.Light.textPrimary)
            Spacer()
            Picker("", selection: $appLanguage) {
                ForEach(AppLanguage.allCases, id: \.self) { language in
                    Text(language.title).tag(language)
                }
            }
            .labelsHidden()
            .frame(width: 170)
            .onChange(of: appLanguage) { _, newValue in
                settings.appLanguage = newValue
                NotificationCenter.default.post(name: QreataL10n.languageDidChangeNotification, object: nil)
            }
        }
    }

    private var effectiveDirectoryPath: String {
        (recordingsDirectory ?? RecorderViewModel.defaultProjectDirectory).path
    }

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = recordingsDirectory ?? RecorderViewModel.defaultProjectDirectory
        guard panel.runModal() == .OK, let url = panel.url else { return }
        setDirectory(url)
    }

    private func resetDirectory() {
        setDirectory(nil)
    }

    private func setDirectory(_ url: URL?) {
        recordingsDirectory = url
        settings.recordingsDirectory = url
        onDirectoryChange(url)
    }

    // MARK: - Конфиденциальность записи

    private var privacySection: some View {
        ScreenSectionCard(title: QreataL10n.tr("settings.privacy")) {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                HStack(spacing: Theme.Spacing.md) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        Text(QreataL10n.tr("settings.focusReminder"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.Light.textPrimary)
                        Text(QreataL10n.tr("settings.focusReminderHint"))
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.Light.textMuted)
                    }
                    Spacer()
                    settingsSwitch(isOn: focusReminderEnabled) {
                        focusReminderEnabled.toggle()
                        settings.focusReminderEnabled = focusReminderEnabled
                    }
                }

                Theme.Light.separator

                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Text(QreataL10n.tr("settings.excludedApps"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.Light.textPrimary)
                    Text(QreataL10n.tr("settings.excludedAppsHint"))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.Light.textMuted)

                    if privacyApplications.isEmpty {
                        Text(QreataL10n.tr("settings.noCaptureApps"))
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.Light.textMuted)
                            .padding(.vertical, 6)
                    } else {
                        VStack(spacing: 6) {
                            ForEach(privacyApplications, id: \.bundleIdentifier) { application in
                                privacyApplicationRow(application)
                            }
                        }
                    }
                }
            }
        }
    }

    private func settingsSwitch(isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Capsule()
                .fill(isOn ? Theme.accent : Theme.Light.line)
                .frame(width: 40, height: 22)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 18, height: 18)
                        .padding(2)
                        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                }
        }
        .buttonStyle(.plain)
        .pointingCursor()
        .accessibilityLabel(QreataL10n.tr("settings.focusReminder"))
        .accessibilityValue(isOn ? QreataL10n.tr("settings.on") : QreataL10n.tr("settings.off"))
    }

    private var privacyApplications: [CaptureApplicationSource] {
        var byIdentifier: [String: CaptureApplicationSource] = [:]
        for application in captureApplications {
            byIdentifier[application.bundleIdentifier] = application
        }
        for identifier in excludedApplicationBundleIdentifiers where byIdentifier[identifier] == nil {
            byIdentifier[identifier] = CaptureApplicationSource(bundleIdentifier: identifier,
                                                                 applicationName: identifier)
        }
        return byIdentifier.values
            .filter { $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .sorted { $0.applicationName.localizedCaseInsensitiveCompare($1.applicationName) == .orderedAscending }
    }

    private func privacyApplicationRow(_ application: CaptureApplicationSource) -> some View {
        let excluded = excludedApplicationBundleIdentifiers.contains(application.bundleIdentifier)
        return Button { toggleExcludedApplication(application.bundleIdentifier) } label: {
            HStack(spacing: 10) {
                Image(systemName: excluded ? "checkmark.square.fill" : "square")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(excluded ? Theme.accent : Theme.Light.textMuted)
                Text(application.applicationName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.Light.textPrimary)
                    .lineLimit(1)
                Spacer()
                Text(application.bundleIdentifier)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Theme.Light.textMuted)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 38)
            .background(Theme.Light.background)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(excluded ? Theme.accent.opacity(0.35) : Theme.Light.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .pointingCursor()
        .accessibilityLabel(QreataL10n.format("settings.excludeAppAccessibility", application.applicationName))
        .accessibilityValue(excluded ? QreataL10n.tr("settings.on") : QreataL10n.tr("settings.off"))
    }

    private func toggleExcludedApplication(_ identifier: String) {
        if excludedApplicationBundleIdentifiers.contains(identifier) {
            excludedApplicationBundleIdentifiers.remove(identifier)
        } else {
            excludedApplicationBundleIdentifiers.insert(identifier)
        }
        let current = settings.capturePrivacyPolicy
        let policy = CapturePrivacyPolicy(
            excludedApplicationBundleIdentifiers: excludedApplicationBundleIdentifiers,
            excludedWindowIDs: current.excludedWindowIDs)
        settings.capturePrivacyPolicy = policy
        onPrivacyChange(policy)
    }

    private func loadCaptureApplications() async {
        guard PermissionsServiceLive().state(of: .screen) == .granted,
              let catalog = try? await CaptureSourceCatalog.loadFromSystem() else { return }
        let userFacingBundleIdentifiers = Set(NSWorkspace.shared.runningApplications.compactMap { application in
            application.activationPolicy == .regular ? application.bundleIdentifier : nil
        })
        captureApplications = catalog.applications.filter {
            userFacingBundleIdentifiers.contains($0.bundleIdentifier)
        }
    }

    // MARK: - Лицензия

    private var licenseSection: some View {
        ScreenSectionCard(title: QreataL10n.tr("settings.license")) {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text(QreataL10n.tr("settings.status"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.Light.textPrimary)
                    Text(licenseStatusText)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.Light.textMuted)
                }
                if let masked = licenseController.maskedStoredKey() {
                    Theme.Light.separator
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        Text(QreataL10n.tr("settings.key"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.Light.textPrimary)
                        Text(masked)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Theme.Light.textMuted)
                    }
                }
                if case .licensed(let email) = licenseController.state {
                    Theme.Light.separator
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        Text(QreataL10n.tr("settings.email"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.Light.textPrimary)
                        Text(email)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.Light.textMuted)
                    }
                }

                Theme.Light.separator

                if case .licensed = licenseController.state {
                    Button(QreataL10n.tr("settings.deactivate"), role: .destructive) {
                        showDeactivateConfirm = true
                    }
                    .buttonStyle(.qreataSecondary)
                    .fixedSize()
                    .confirmationDialog(QreataL10n.tr("settings.deactivateQuestion"), isPresented: $showDeactivateConfirm) {
                        Button(QreataL10n.tr("settings.deactivate"), role: .destructive) {
                            licenseController.deactivate()
                        }
                        Button(QreataL10n.tr("settings.cancel"), role: .cancel) {}
                    } message: {
                        Text(QreataL10n.tr("settings.deactivateMessage"))
                    }
                } else {
                    Button(QreataL10n.tr("settings.enterKey"), action: onOpenLicenseSheet)
                        .buttonStyle(.qreataPrimary)
                        .fixedSize()
                }
            }
        }
    }

    private var licenseStatusText: String {
        switch licenseController.state {
        case .trial(let daysLeft):
            return QreataL10n.format("settings.trialDays", daysLeft)
        case .expired:
            return QreataL10n.tr("settings.trialExpired")
        case .licensed:
            return QreataL10n.tr("settings.licenseActive")
        }
    }
}
