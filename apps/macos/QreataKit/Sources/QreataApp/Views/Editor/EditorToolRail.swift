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
                .buttonStyle(.plain)
                .foregroundStyle(selection == tool ? Theme.accent : Theme.Light.textMuted)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                        .fill(selection == tool ? Theme.Light.accentSoft : .clear)
                )
                .help(tool.title)
                .pointingCursor()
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
