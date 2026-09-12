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
        ScreenPageContainer(title: QreataL10n.tr("accounts.title")) {
            ScreenSectionCard(title: "Qreata Cloud") {
                QreataCloudSheet(embedded: true)
            }
            ScreenSectionCard(title: QreataL10n.tr("accounts.googleDrive")) {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    HStack(spacing: Theme.Spacing.row) {
                        Text("G")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(width: 36, height: 36)
                            .background(Theme.Light.sunken)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                            Text(QreataL10n.tr("accounts.googleDrive"))
                                .font(.system(size: 14, weight: .semibold))
                            Text(QreataL10n.tr("accounts.driveHint"))
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.Light.textSecondary)
                        }
                    }
                    Theme.Light.separator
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
                Text(QreataL10n.format("accounts.connectedAs", email))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.Light.textMuted)
                Button(QreataL10n.tr("accounts.disconnect"), role: .destructive) {
                    showDisconnectConfirm = true
                }
                .buttonStyle(.qreataSecondary)
                .fixedSize()
                .confirmationDialog(QreataL10n.tr("accounts.disconnectQuestion"), isPresented: $showDisconnectConfirm) {
                    Button(QreataL10n.tr("accounts.disconnect"), role: .destructive) {
                        driveController.disconnect()
                    }
                    Button(QreataL10n.tr("settings.cancel"), role: .cancel) {}
                }
            }
        case .connecting:
            HStack(spacing: Theme.Spacing.sm) {
                ProgressView()
                    .controlSize(.small)
                Text(QreataL10n.tr("accounts.connecting"))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.Light.textMuted)
            }
        case .disconnected:
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text(QreataL10n.tr("accounts.notConnected"))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.Light.textMuted)
                Button(QreataL10n.tr("accounts.connect")) {
                    Task { await driveController.connect() }
                }
                .buttonStyle(.qreataPrimary)
                .fixedSize()
            }
        case .missingClientID:
            Text(QreataL10n.tr("accounts.comingSoon"))
                .font(.system(size: 12))
                .foregroundStyle(Theme.Light.textMuted)
        }
    }
}
