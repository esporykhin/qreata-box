import SwiftUI

/// «Настройки» sheet — wraps `SettingsView`'s existing tab content (unchanged) in a small
/// header with an explicit «Готово» close button, now that Settings is a sheet over the
/// main window instead of its own `NSWindow` (which had a native title bar to close it).
struct SettingsSheetView: View {
    let settings: AppSettings
    @ObservedObject var licenseController: LicenseController
    @ObservedObject var driveController: GoogleDriveController
    var initialTab: SettingsTab = .general
    var onDirectoryChange: (URL?) -> Void = { _ in }
    var onOpenLicenseSheet: () -> Void = {}

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Настройки")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button("Готово") { dismiss() }
                    .buttonStyle(.qreataSecondary)
                    .fixedSize()
            }
            .padding(Theme.Spacing.md)

            Theme.Light.separator

            SettingsView(settings: settings,
                         licenseController: licenseController,
                         driveController: driveController,
                         initialTab: initialTab,
                         onDirectoryChange: onDirectoryChange,
                         onOpenLicenseSheet: onOpenLicenseSheet)
        }
        .frame(width: 480)
    }
}
