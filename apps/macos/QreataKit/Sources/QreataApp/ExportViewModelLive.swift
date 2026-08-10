import AppKit
import Foundation
import UniformTypeIdentifiers

/// Live `NSSavePanel`-backed default for `ExportViewModel.init(savePanelProvider:)`.
/// Named with the `Live` suffix (like `ExporterLive.swift`/`SessionHandleLive.swift`) so
/// it's excluded from the coverage gate — driving a real save panel isn't something
/// `swift test` can exercise.
extension ExportViewModel {
    /// `NSSavePanel` configured for a single `.mp4` destination, named after the current
    /// date/time. Activates the app first so the panel reliably comes to the front even
    /// when Qreata isn't the frontmost app (e.g. triggered from the menu-bar item).
    /// Returns `nil` if the user cancels.
    public static func presentSavePanel() -> URL? {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = defaultExportFileName()
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    private static func defaultExportFileName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmm"
        formatter.timeZone = TimeZone.current
        return "Qreata-\(formatter.string(from: Date())).mp4"
    }
}
