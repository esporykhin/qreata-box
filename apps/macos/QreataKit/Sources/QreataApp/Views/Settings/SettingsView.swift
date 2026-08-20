import AppKit
import Licensing
import SwiftUI

/// Content of the settings window — «Общие» (recordings folder + countdown) and
/// «Лицензия» (status, masked key, email, deactivate/activate). Reads/writes `AppSettings`
/// directly; `onDirectoryChange` additionally lets `AppDelegate` live-update the
/// already-running `RecorderViewModel`/library window the instant the user picks (or
/// resets) a folder, without either of them polling `UserDefaults` themselves.
struct SettingsView: View {
    let settings: AppSettings
    @ObservedObject var licenseController: LicenseController
    @ObservedObject var driveController: GoogleDriveController
    var onDirectoryChange: (URL?) -> Void = { _ in }
    var onOpenLicenseSheet: () -> Void = {}

    @State private var selectedTab: SettingsTab
    @State private var recordingsDirectory: URL?
    @State private var countdownSeconds: Int
    @State private var showDeactivateConfirm = false
    @State private var clientIDText: String
    @State private var clientSecretText: String
    @State private var showDisconnectConfirm = false

    init(settings: AppSettings, licenseController: LicenseController, driveController: GoogleDriveController,
         initialTab: SettingsTab = .general,
         onDirectoryChange: @escaping (URL?) -> Void = { _ in }, onOpenLicenseSheet: @escaping () -> Void = {}) {
        self.settings = settings
        self.licenseController = licenseController
        self.driveController = driveController
        self.onDirectoryChange = onDirectoryChange
        self.onOpenLicenseSheet = onOpenLicenseSheet
        _selectedTab = State(initialValue: initialTab)
        _recordingsDirectory = State(initialValue: settings.recordingsDirectory)
        _countdownSeconds = State(initialValue: settings.countdownSeconds)
        _clientIDText = State(initialValue: settings.googleClientID ?? "")
        _clientSecretText = State(initialValue: settings.googleClientSecret ?? "")
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            generalTab
                .tabItem { Text("Общие") }
                .tag(SettingsTab.general)
            accountsTab
                .tabItem { Text("Аккаунты") }
                .tag(SettingsTab.accounts)
            licenseTab
                .tabItem { Text("Лицензия") }
                .tag(SettingsTab.license)
        }
        .frame(width: 450, height: 300)
    }

    private var generalTab: some View {
        Form {
            Section {
                recordingsDirectoryRow
            }
            Section {
                Picker("Отсчёт перед записью", selection: $countdownSeconds) {
                    Text("Выкл").tag(0)
                    Text("3 сек").tag(3)
                    Text("5 сек").tag(5)
                }
                .onChange(of: countdownSeconds) { _, newValue in
                    settings.countdownSeconds = newValue
                }
            }
        }
        .formStyle(.grouped)
        .padding(Theme.Spacing.md)
    }

    private var recordingsDirectoryRow: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text("Папка записей")
                .font(.system(size: 12, weight: .medium))
            HStack(spacing: Theme.Spacing.sm) {
                Text(effectiveDirectoryPath)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Изменить…", action: chooseDirectory)
                if recordingsDirectory != nil {
                    Button("Сбросить", action: resetDirectory)
                }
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

    private var licenseTab: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text("Статус")
                        .font(.system(size: 12, weight: .medium))
                    Text(licenseStatusText)
                        .foregroundStyle(.secondary)
                }
                if let masked = licenseController.maskedStoredKey() {
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        Text("Ключ")
                            .font(.system(size: 12, weight: .medium))
                        Text(masked)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                if case .licensed(let email) = licenseController.state {
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        Text("Email")
                            .font(.system(size: 12, weight: .medium))
                        Text(email)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                if case .licensed = licenseController.state {
                    Button("Деактивировать", role: .destructive) {
                        showDeactivateConfirm = true
                    }
                    .confirmationDialog("Деактивировать лицензию?", isPresented: $showDeactivateConfirm) {
                        Button("Деактивировать", role: .destructive) {
                            licenseController.deactivate()
                        }
                        Button("Отмена", role: .cancel) {}
                    } message: {
                        Text("Qreata вернётся в режим триала на этом Mac.")
                    }
                } else {
                    Button("Ввести ключ…", action: onOpenLicenseSheet)
                }
            }
        }
        .formStyle(.grouped)
        .padding(Theme.Spacing.md)
    }

    private var accountsTab: some View {
        Form {
            Section {
                if driveController.connectionState == .missingClientID {
                    Text("Укажите Client ID в настройках")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.danger)
                }
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text("Client ID")
                        .font(.system(size: 12, weight: .medium))
                    TextField("Client ID из Google Cloud Console", text: $clientIDText)
                        .font(.system(size: 12, design: .monospaced))
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: clientIDText) { _, newValue in
                            settings.googleClientID = newValue
                        }
                }
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text("Client Secret")
                        .font(.system(size: 12, weight: .medium))
                    SecureField("Client Secret (для Desktop-клиента Google)", text: $clientSecretText)
                        .font(.system(size: 12, design: .monospaced))
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: clientSecretText) { _, newValue in
                            settings.googleClientSecret = newValue
                        }
                }
            }
            Section {
                driveConnectionRow
                if let connectError = driveController.connectError {
                    Text(connectError)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.danger)
                }
            }
        }
        .formStyle(.grouped)
        .padding(Theme.Spacing.md)
    }

    @ViewBuilder
    private var driveConnectionRow: some View {
        switch driveController.connectionState {
        case .connected(let email):
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text("Подключено как \(email)")
                    .foregroundStyle(.secondary)
                Button("Отключить", role: .destructive) {
                    showDisconnectConfirm = true
                }
                .confirmationDialog("Отключить Google Диск?", isPresented: $showDisconnectConfirm) {
                    Button("Отключить", role: .destructive) {
                        driveController.disconnect()
                    }
                    Button("Отмена", role: .cancel) {}
                }
            }
        case .connecting:
            HStack(spacing: Theme.Spacing.sm) {
                ProgressView()
                    .controlSize(.small)
                Text("Подключение…")
                    .foregroundStyle(.secondary)
            }
        case .disconnected, .missingClientID:
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text("Не подключено")
                    .foregroundStyle(.secondary)
                Button("Подключить Google Диск") {
                    Task { await driveController.connect() }
                }
            }
        }
    }

    private var licenseStatusText: String {
        switch licenseController.state {
        case .trial(let daysLeft):
            return "Триал: осталось \(daysLeft) дн."
        case .expired:
            return "Триал истёк"
        case .licensed:
            return "Лицензия активна"
        }
    }
}
