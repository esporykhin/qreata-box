import AppKit
import EditModel
import SwiftUI

/// "Фон" effects-panel card: solid color / gradient / blur / image background type
/// picker plus its per-type controls. Split out of `EffectsPanelView` — bindings/actions
/// moved verbatim, only wrapped in the new card styling.
struct BackgroundSection: View {
    @ObservedObject var viewModel: EditorViewModel

    /// Solid-color presets, verbatim from `apps/web/components/effects-panel.tsx`.
    private static let presetColors = [
        "#000000", "#1a1a2e", "#16213e", "#0f3460",
        "#1e3a5f", "#2d4a3e", "#3d3d3d", "#4a4a4a",
        "#ffffff", "#f5f5f5", "#e8e8e8", "#d4d4d4",
        "#ff6b6b", "#feca57", "#48dbfb", "#ff9ff3",
        "#54a0ff", "#5f27cd", "#00d2d3", "#1dd1a1"
    ]

    /// Gradient presets, verbatim from `apps/web/components/effects-panel.tsx`.
    private static let presetGradients: [(from: String, to: String)] = [
        ("#667eea", "#764ba2"),
        ("#f093fb", "#f5576c"),
        ("#4facfe", "#00f2fe"),
        ("#43e97b", "#38f9d7"),
        ("#fa709a", "#fee140"),
        ("#a8edea", "#fed6e3"),
        ("#ff0844", "#ffb199"),
        ("#30cfd0", "#330867")
    ]

    private static let colorGridColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 5)
    private static let gradientGridColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Theme.sectionHeader(QreataL10n.tr("effects.background"), icon: "paintpalette")

            QreataSegmentedPicker(selection: backgroundTypeBinding, options: [
                (.solid, QreataL10n.tr("effects.color")), (.gradient, QreataL10n.tr("effects.gradient")),
                (.blur, QreataL10n.tr("effects.blur")), (.image, QreataL10n.tr("effects.photo"))
            ], columns: 2)

            switch viewModel.state.background.type {
            case .solid: solidBackgroundControls
            case .gradient: gradientBackgroundControls
            case .blur: blurBackgroundControls
            case .image: imageBackgroundControls
            }
        }
        .qreataSectionCard()
    }

    private var backgroundTypeBinding: Binding<BackgroundType> {
        Binding(
            get: { viewModel.state.background.type },
            set: { type in updateBackground { $0.type = type } }
        )
    }

    private var solidBackgroundControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: Self.colorGridColumns, spacing: 6) {
                ForEach(Self.presetColors, id: \.self) { hex in
                    colorSwatch(hex, selected: viewModel.state.background.color == hex) {
                        updateBackground { $0.color = hex }
                    }
                }
            }
            ColorPicker(QreataL10n.tr("effects.customColor"), selection: Binding(
                get: { Color(hex: viewModel.state.background.color ?? "#000000") },
                set: { color in
                    let hex = color.hexString
                    updateBackground { $0.color = hex.isEmpty ? "#000000" : hex }
                }
            ))
        }
    }

    private var gradientBackgroundControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: Self.gradientGridColumns, spacing: 6) {
                ForEach(Self.presetGradients, id: \.from) { preset in
                    gradientSwatch(preset)
                }
            }
            HStack {
                Text(QreataL10n.tr("effects.angle"))
                QreataSlider(value: angleBinding, in: 0...360, step: 1)
                Text("\(Int(viewModel.state.background.gradientAngle ?? 135))°")
                    .monospacedDigit()
                    .frame(width: 40, alignment: .trailing)
            }
        }
    }

    private var angleBinding: Binding<Double> {
        Binding(
            get: { viewModel.state.background.gradientAngle ?? 135 },
            set: { angle in updateBackground { $0.gradientAngle = angle } }
        )
    }

    private var blurBackgroundControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(QreataL10n.tr("effects.blurStrength"))
                QreataSlider(value: blurBinding, in: 5...50, step: 1)
                Text("\(Int(viewModel.state.background.blurAmount ?? 20))")
                    .monospacedDigit()
                    .frame(width: 30, alignment: .trailing)
            }
        }
    }

    private var blurBinding: Binding<Double> {
        Binding(
            get: { viewModel.state.background.blurAmount ?? 20 },
            set: { amount in updateBackground { $0.blurAmount = amount } }
        )
    }

    private var imageBackgroundControls: some View {
        TextField("https://…", text: Binding(
            get: { viewModel.state.background.imageUrl ?? "" },
            set: { url in updateBackground { $0.imageUrl = url } }
        ))
        .qreataField()
    }

    private func colorSwatch(_ hex: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: Theme.Radius.swatch, style: .continuous)
                .fill(Color(hex: hex))
                .frame(width: 24, height: 24)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.swatch, style: .continuous)
                        .stroke(selected ? Theme.accent : .clear, lineWidth: 2)
                )
        }
        .buttonStyle(.plain)
        .pointingCursor()
    }

    private func gradientSwatch(_ preset: (from: String, to: String)) -> some View {
        let selected = viewModel.state.background.gradientFrom == preset.from
            && viewModel.state.background.gradientTo == preset.to
        return Button {
            updateBackground {
                $0.gradientFrom = preset.from
                $0.gradientTo = preset.to
            }
        } label: {
            RoundedRectangle(cornerRadius: Theme.Radius.swatch, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: preset.from), Color(hex: preset.to)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 24, height: 24)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.swatch, style: .continuous)
                        .stroke(selected ? Theme.accent : .clear, lineWidth: 2)
                )
        }
        .buttonStyle(.plain)
        .pointingCursor()
    }

    private func updateBackground(_ mutate: (inout BackgroundState) -> Void) {
        var next = viewModel.state.background
        mutate(&next)
        viewModel.setBackground(next)
    }
}

// MARK: - Color hex encoding

extension Color {
    /// Encodes as `#rrggbb`; returns `""` if the color can't be represented in the
    /// device RGB space (practically never, for colors produced by `ColorPicker`).
    var hexString: String {
        guard let ns = NSColor(self).usingColorSpace(.deviceRGB) else { return "" }
        let r = Int(round(ns.redComponent * 255))
        let g = Int(round(ns.greenComponent * 255))
        let b = Int(round(ns.blueComponent * 255))
        return String(format: "#%02x%02x%02x", r, g, b)
    }
}
