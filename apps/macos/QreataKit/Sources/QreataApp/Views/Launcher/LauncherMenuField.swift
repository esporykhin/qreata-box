import SwiftUI

/// Readable replacement for the launcher panel's `Picker`s ("Экран", "Устройство",
/// "Качество"): SwiftUI's `.menu`-style `Picker` renders its closed-state value in whatever
/// grey the system control chrome defaults to — invisible against the panel's card
/// background (user report: "Дроплауны галимые. Не видно."). This draws its own closed-state
/// chrome instead (explicit `Theme.Launcher.textPrimary` value text over a white fill with a
/// 1px line border — so it can never blend into the background regardless of system
/// appearance), wrapping a plain `Menu`. The popup itself follows the panel's `NSAppearance`
/// (`LauncherWindowController` pins it to `.aqua`, matching this light design system), so a
/// native `Menu`'s popup renders dark-on-white text just like the rest of the panel.
struct LauncherMenuField<Value: Hashable>: View {
    /// One selectable row: `value` is what gets written back into `selection`, `label` is
    /// the Russian text shown for it (both in the closed field and the open menu).
    struct Item {
        let value: Value
        let label: String

        init(_ value: Value, _ label: String) {
            self.value = value
            self.label = label
        }
    }

    let items: [Item]
    @Binding var selection: Value
    /// Shown in the closed field when `selection` doesn't match any `items` entry (should
    /// not normally happen, but keeps the control from rendering blank rather than crash).
    var placeholder: String = "—"

    private var selectedLabel: String {
        items.first(where: { $0.value == selection })?.label ?? placeholder
    }

    var body: some View {
        Menu {
            ForEach(items, id: \.value) { item in
                Button {
                    selection = item.value
                } label: {
                    if item.value == selection {
                        Label(item.label, systemImage: "checkmark")
                    } else {
                        Text(item.label)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(selectedLabel)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.Launcher.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.Launcher.textMuted)
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .frame(minWidth: 150, maxWidth: 200)
            .background(Theme.Launcher.surface)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Launcher.Radius.control, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Launcher.Radius.control, style: .continuous)
                    .strokeBorder(Theme.Launcher.line, lineWidth: 1)
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}
