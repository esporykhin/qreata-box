import AppKit
import Licensing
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
    var onOpenLicenseSheet: () -> Void = {}

    @State private var recordingsDirectory: URL?
    @State private var countdownSeconds: Int
    @State private var appLanguage: AppLanguage
    @State private var showDeactivateConfirm = false

    init(settings: AppSettings, licenseController: LicenseController,
         onDirectoryChange: @escaping (URL?) -> Void = { _ in }, onOpenLicenseSheet: @escaping () -> Void = {}) {
        self.settings = settings
        self.licenseController = licenseController
        self.onDirectoryChange = onDirectoryChange
        self.onOpenLicenseSheet = onOpenLicenseSheet
        _recordingsDirectory = State(initialValue: settings.recordingsDirectory)
        _countdownSeconds = State(initialValue: settings.countdownSeconds)
        _appLanguage = State(initialValue: settings.appLanguage)
    }

    var body: some View {
        ScreenPageContainer(title: QreataL10n.tr("settings.title")) {
            generalSection
            licenseSection
        }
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
