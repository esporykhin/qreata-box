import SwiftUI

/// «Аккаунты» sidebar screen — the Google Drive connection card. Google Drive is Qreata's
/// own app-level integration (a single OAuth client baked into the app at build time via
/// `QreataGoogleClientID`/`QreataGoogleClientSecret` Info.plist keys — see
/// `AppDelegate.applicationDidFinishLaunching` and docs/macos-google-drive-setup.md), so
/// this screen never shows a Client ID/Secret field: it only reflects
/// `GoogleDriveController.connectionState`.
struct AccountsScreenView: View {
    @ObservedObject var driveController: GoogleDriveController

    @State private var showDisconnectConfirm = false

    var body: some View {
        ScreenPageContainer(title: "Аккаунты") {
            ScreenSectionCard(title: "Google Диск") {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    driveConnectionRow
                    if let connectError = driveController.connectError {
                        Text(connectError)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.danger)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var driveConnectionRow: some View {
        switch driveController.connectionState {
        case .connected(let email):
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text("Подключено как \(email)")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.Light.textMuted)
                Button("Отключить", role: .destructive) {
                    showDisconnectConfirm = true
                }
                .buttonStyle(.qreataSecondary)
                .fixedSize()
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
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.Light.textMuted)
            }
        case .disconnected:
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text("Не подключено")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.Light.textMuted)
                Button("Подключить Google Диск") {
                    Task { await driveController.connect() }
                }
                .buttonStyle(.qreataPrimary)
                .fixedSize()
            }
        case .missingClientID:
            Text("Интеграция с Google Диском появится в ближайшем обновлении.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.Light.textMuted)
        }
    }
}
