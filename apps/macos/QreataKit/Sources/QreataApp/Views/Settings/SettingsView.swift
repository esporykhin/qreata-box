import AppKit
import SwiftUI

/// Content of the settings window — currently a single «Общие» tab (recordings folder +
/// countdown). Reads/writes `AppSettings` directly; `onDirectoryChange` additionally lets
/// `AppDelegate` live-update the already-running `RecorderViewModel`/library window the
/// instant the user picks (or resets) a folder, without either of them polling
/// `UserDefaults` themselves.
struct SettingsView: View {
    let settings: AppSettings
    var onDirectoryChange: (URL?) -> Void = { _ in }

    @State private var selectedTab: SettingsTab
    @State private var recordingsDirectory: URL?
    @State private var countdownSeconds: Int

    init(settings: AppSettings, initialTab: SettingsTab = .general, onDirectoryChange: @escaping (URL?) -> Void = { _ in }) {
        self.settings = settings
        self.onDirectoryChange = onDirectoryChange
        _selectedTab = State(initialValue: initialTab)
        _recordingsDirectory = State(initialValue: settings.recordingsDirectory)
        _countdownSeconds = State(initialValue: settings.countdownSeconds)
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            generalTab
                .tabItem { Text("Общие") }
                .tag(SettingsTab.general)
        }
        .frame(width: 450, height: 260)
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
}
