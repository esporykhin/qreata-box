import Foundation

/// Which top-level tab the editor's right panel is showing — "Эффекты" (background/
/// video/zoom/camera/cursor controls) or "Транскрипт" (the transcription UI, moved out
/// of the effects list per the user's report that it belonged on its own tab). Pure
/// value type so the tab list/labels are unit-testable without touching SwiftUI.
public enum EditorPanelTab: String, CaseIterable, Identifiable, Hashable {
    case effects
    case transcript

    public var id: String { rawValue }

    /// Russian label shown in the panel's segmented control.
    public var title: String {
        switch self {
        case .effects: "Эффекты"
        case .transcript: "Транскрипт"
        }
    }
}
