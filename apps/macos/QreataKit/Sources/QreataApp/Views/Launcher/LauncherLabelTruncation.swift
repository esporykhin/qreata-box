import Foundation

/// Pure label-truncation logic for the launcher's bottom-bar chips (mic/camera/screen
/// picker labels) — split out from the views themselves so it's testable without any
/// SwiftUI/AppKit scaffolding.
enum LauncherLabelTruncation {
    /// Truncates `text` to at most `maxLength` characters, appending an ellipsis when
    /// anything was cut. `maxLength <= 0` degenerates to just the ellipsis (never
    /// negative-index-crashes). Already-short text is returned unchanged.
    static func truncated(_ text: String, to maxLength: Int) -> String {
        guard maxLength > 0 else { return text.isEmpty ? "" : "…" }
        guard text.count > maxLength else { return text }
        return String(text.prefix(maxLength)) + "…"
    }
}
