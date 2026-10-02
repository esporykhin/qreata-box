import Foundation

/// Left-rail destinations in the Tella-style editor shell. Selecting one opens its
/// contextual panel (300pt, white card) between the rail and the preview; selecting the
/// already-selected tool again closes the panel. Which tools are shown depends on the
/// open project's tracks — `available(hasCamera:hasCursor:hasMic:)` filters the fixed
/// list down to what actually applies. Pure value type, no SwiftUI dependency, so the
/// list/labels/availability matrix are unit-testable without touching a view.
public enum EditorTool: String, CaseIterable, Identifiable {
    /// «Обрезка» — `CutSection` (one-click silence/filler-word cleanup) plus
    /// Разделить/Удалить help text.
    case cut
    /// «Макет» — `VideoSection` (padding/corner radius) + `BackgroundSection`.
    case layout
    /// «Zoom» — `ZoomSection`.
    case zoom
    /// «Стиль» — `CameraSection` (camera bubble shape/size/background). Only available
    /// when the project has a camera recording.
    case style
    /// «Курсор» — `CursorSection`. Only available when the project has a cursor track.
    case cursor
    /// «Аудио» — independent microphone/system-audio gain and mute controls. Only
    /// available when the project has a microphone recording.
    case audio
    case privacy

    public var id: String { rawValue }

    /// Localized label shown under the rail icon and as its tooltip.
    public var title: String {
        switch self {
        case .cut: return QreataL10n.tr("editor.tool.cut")
        case .layout: return QreataL10n.tr("editor.tool.layout")
        case .zoom: return QreataL10n.tr("editor.tool.zoom")
        case .style: return QreataL10n.tr("editor.tool.style")
        case .cursor: return QreataL10n.tr("editor.tool.cursor")
        case .audio: return QreataL10n.tr("editor.tool.audio")
        case .privacy: return QreataL10n.tr("privacy.title")
        }
    }

    /// SF Symbol shown on the rail button.
    public var systemImage: String {
        switch self {
        case .cut: return "scissors"
        case .layout: return "rectangle.on.rectangle"
        case .zoom: return "plus.magnifyingglass"
        case .style: return "person.crop.square"
        case .cursor: return "cursorarrow"
        case .audio: return "waveform"
        case .privacy: return "eye.slash"
        }
    }

    /// Filters the fixed tool list down to what applies to a project: `.cut`/`.layout`/
    /// `.zoom` are always available (every project has a screen recording and can be
    /// cut/laid out/zoomed); `.style` needs a camera track, `.cursor` needs a cursor
    /// track, `.audio` needs a mic track. Order matches `allCases` (the rail's fixed
    /// display order), not the order tracks are passed in.
    public static func available(hasCamera: Bool, hasCursor: Bool, hasMic: Bool) -> [EditorTool] {
        allCases.filter { tool in
            switch tool {
            case .cut, .layout, .zoom, .privacy: return true
            case .style: return hasCamera
            case .cursor: return hasCursor
            case .audio: return hasMic
            }
        }
    }
}
