import SwiftUI

/// Left tool rail of the editor shell: a fixed-width (56pt) column of icon buttons, one
/// per available `EditorTool` (per `EditorTool.available(hasCamera:hasCursor:hasMic:)`).
/// Tapping the already-selected tool deselects it, closing the contextual panel —
/// tapping any other tool switches to it.
struct EditorToolRail: View {
    let tools: [EditorTool]
    @Binding var selection: EditorTool?

    private static let buttonSize: CGFloat = 48

    var body: some View {
        VStack(spacing: Theme.Spacing.sm) {
            ForEach(tools) { tool in
                Button {
                    selection = (selection == tool) ? nil : tool
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tool.systemImage)
                            .font(.system(size: 16, weight: .medium))
                        Text(tool.title)
                            .font(.system(size: 9, weight: .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(width: Self.buttonSize, height: Self.buttonSize)
                }
                .buttonStyle(EditorToolRailButtonStyle(isSelected: selection == tool))
                .help(tool.title)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, Theme.Spacing.md)
        .frame(width: 56)
        .frame(maxHeight: .infinity)
        .background(Theme.Light.sidebar)
        .overlay(alignment: .trailing) {
            Rectangle().fill(Theme.Light.line).frame(width: 1)
        }
    }
}

private struct EditorToolRailButtonStyle: ButtonStyle {
    let isSelected: Bool
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isSelected || isHovered ? Theme.accent : Theme.Light.textMuted)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                    .fill(isSelected ? Theme.Light.accentSoft
                          : (isHovered ? Theme.Light.accentSoft.opacity(0.55) : .clear))
            )
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .onHover { isHovered = $0 }
            .pointingCursor()
    }
}
