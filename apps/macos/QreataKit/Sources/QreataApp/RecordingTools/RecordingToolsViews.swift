import SwiftUI

/// Floating bar shown while a drawing tool is active — the dark capsule language of the
/// recording pill, because both sit on top of the user's screen rather than inside a window.
struct RecordingToolbarView: View {
    @ObservedObject var controller: RecordingToolsController

    var body: some View {
        VStack(spacing: 6) {
            bar
            if let notice = controller.notice {
                Text(notice)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Capsule().fill(Color(hex: "#191919").opacity(0.92)))
                    .fixedSize()
            }
        }
        .padding(8)
        .fixedSize()
    }

    private var bar: some View {
        HStack(spacing: 6) {
            ForEach(RecordingTool.allCases) { tool in
                Button { controller.toggle(tool) } label: {
                    Image(systemName: tool.symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 30, height: 30)
                        .background(RoundedRectangle(cornerRadius: 8)
                            .fill(controller.activeTool == tool ? Color(hex: "#F43F5E") : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(QreataL10n.tr(tool.titleKey)) · \(tool.shortcut)")
                .accessibilityLabel(QreataL10n.tr(tool.titleKey))
            }
            divider
            ForEach(RecordingToolColor.palette) { color in
                Button { controller.color = color } label: {
                    Circle().fill(Color(hex: color.hex))
                        .frame(width: 16, height: 16)
                        .overlay(Circle().stroke(Color.white.opacity(0.35), lineWidth: 1))
                        .padding(3)
                        .overlay(Circle().stroke(Color.white, lineWidth: controller.color == color ? 2 : 0))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(QreataL10n.tr("tools.color")) \(color.hex)")
            }
            .opacity(controller.activeTool == .blurArea ? 0.35 : 1)
            divider
            iconButton("arrow.uturn.backward", key: "tools.undo", hint: "⌘Z") { controller.undo() }
                .disabled(controller.itemCount == 0)
                .opacity(controller.itemCount == 0 ? 0.35 : 1)
            iconButton("trash", key: "tools.clear", hint: nil) { controller.clear() }
                .disabled(!controller.hasMarks)
                .opacity(controller.hasMarks ? 1 : 0.35)
            if controller.activeTool != nil {
                Button { controller.deactivate() } label: {
                    Text(QreataL10n.tr("tools.done"))
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(Capsule().fill(Color.white.opacity(0.14)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Esc")
            }
            divider
            Button { controller.onStop?() } label: {
                ZStack {
                    Circle().fill(Color(hex: "#F43F5E")).frame(width: 28, height: 28)
                    RoundedRectangle(cornerRadius: 2).fill(Color.white).frame(width: 10, height: 10)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("\(QreataL10n.tr("recording.stop")) · \(RecordingToolsHotKey.stopName)")
            .accessibilityLabel(QreataL10n.tr("recording.stop"))
        }
        .foregroundStyle(Color.white.opacity(0.92))
        .padding(.horizontal, 10)
        .frame(height: 44)
        .background(Capsule().fill(Color(hex: "#191919").opacity(0.94))
            .overlay(Capsule().stroke(Color.white.opacity(0.10), lineWidth: 1)))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
    }

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.16)).frame(width: 1, height: 18).padding(.horizontal, 2)
    }

    private func iconButton(_ symbol: String, key: String, hint: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(hint.map { "\(QreataL10n.tr(key)) · \($0)" } ?? QreataL10n.tr(key))
        .accessibilityLabel(QreataL10n.tr(key))
    }
}

/// The recording pill's tools dropdown: everything that can be done to the picture while
/// recording, in one place. Light card, same canon as the bubble's background picker.
struct RecordingToolsMenuView: View {
    @ObservedObject var controller: RecordingToolsController
    let elementCount: Int
    let onPickElements: () -> Void
    let onSelect: (RecordingTool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            header(QreataL10n.tr("tools.section.hide"))
            toolRow(.blurArea, subtitle: QreataL10n.tr("tools.blurArea.hint"),
                    count: controller.blurAreaCount + elementCount)
            header(QreataL10n.tr("tools.section.draw")).padding(.top, 6)
            ForEach(RecordingTool.drawing) { tool in
                toolRow(tool, subtitle: tool == .laser ? QreataL10n.tr("tools.laser.hint") : nil, count: 0)
            }
            if controller.itemCount + elementCount > 0 {
                Divider().padding(.vertical, 4)
                HStack(spacing: 6) {
                    footerButton("arrow.uturn.backward", QreataL10n.tr("tools.undo")) { controller.undo() }
                    footerButton("trash", QreataL10n.tr("tools.clear")) { controller.clear() }
                }
            }
            Text(QreataL10n.format("tools.hotKeyHint", RecordingToolsHotKey.drawName, RecordingToolsHotKey.stopName))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.Light.textSecondary)
                .padding(.horizontal, 8).padding(.top, 6)
            Text(QreataL10n.tr("tools.burnedIn"))
                .font(.system(size: 11))
                .foregroundStyle(Theme.Light.textMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8).padding(.top, 2).padding(.bottom, 2)
        }
        .padding(8)
        .frame(width: 288)
        .background(RoundedRectangle(cornerRadius: 16).fill(Theme.Light.surface)
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.Light.line, lineWidth: 1)))
    }

    private func header(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(Theme.Light.textMuted)
            .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 2)
    }

    private func toolRow(_ tool: RecordingTool, subtitle: String?, count: Int) -> some View {
        row(symbol: tool.symbol, title: QreataL10n.tr(tool.titleKey), subtitle: subtitle,
            trailing: count > 0 ? "\(count)" : tool.shortcut, selected: controller.activeTool == tool) { onSelect(tool) }
    }

    private func row(symbol: String, title: String, subtitle: String?, trailing: String?, selected: Bool,
                     action: @escaping () -> Void) -> some View {
        MenuRow(symbol: symbol, title: title, subtitle: subtitle, trailing: trailing, selected: selected, action: action)
    }

    private func footerButton(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.Light.textPrimary)
                .frame(maxWidth: .infinity).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.Light.controlFill))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private struct MenuRow: View {
        let symbol: String
        let title: String
        let subtitle: String?
        let trailing: String?
        let selected: Bool
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                HStack(spacing: 10) {
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(selected ? Theme.Light.accent : Theme.Light.textPrimary)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.Light.textPrimary)
                        if let subtitle {
                            Text(subtitle).font(.system(size: 11)).foregroundStyle(Theme.Light.textMuted)
                        }
                    }
                    Spacer(minLength: 8)
                    if let trailing {
                        Text(trailing)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.Light.textMuted)
                            .padding(.horizontal, 6).frame(minWidth: 20, minHeight: 18)
                            .background(RoundedRectangle(cornerRadius: 5).fill(Theme.Light.controlFill))
                    }
                }
                .padding(.horizontal, 8)
                .frame(minHeight: subtitle == nil ? 32 : 40)
                .background(RoundedRectangle(cornerRadius: 9)
                    .fill(selected ? Theme.Light.accentSoft : (hovering ? Theme.Light.controlFill : Color.clear)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
        }
    }
}
