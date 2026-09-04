import AppKit
import EditModel
import SwiftUI
import UniformTypeIdentifiers

/// "Фон" effects-panel card: solid color / gradient / blur / image background type
/// picker plus its per-type controls. Split out of `EffectsPanelView` — bindings/actions
/// moved verbatim, only wrapped in the new card styling.
struct BackgroundSection: View {
    @ObservedObject var viewModel: EditorViewModel
    @State private var photoError: String?
    @State private var solidHexInput = ""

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
        .alert(QreataL10n.tr("effects.photoImportFailed"), isPresented: Binding(
            get: { photoError != nil },
            set: { if !$0 { photoError = nil } }
        )) {
            Button(QreataL10n.tr("common.ok"), role: .cancel) { photoError = nil }
        } message: {
            Text(photoError ?? "")
        }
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
            QreataSettingRow(QreataL10n.tr("effects.customColor")) {
                TextField("#1A1A2E", text: $solidHexInput)
                    .qreataField()
                    .frame(width: 112)
                    .monospacedDigit()
                    .onSubmit { commitSolidHex() }
            }
            .onAppear { solidHexInput = (viewModel.state.background.color ?? "#000000").uppercased() }
        }
    }

    private var gradientBackgroundControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: Self.gradientGridColumns, spacing: 6) {
                ForEach(Self.presetGradients, id: \.from) { preset in
                    gradientSwatch(preset)
                }
            }
            QreataLabeledSlider(QreataL10n.tr("effects.angle"),
                                 valueText: "\(Int(viewModel.state.background.gradientAngle ?? 135))°",
                                 value: angleBinding, in: 0...360, step: 1)
        }
    }

    private var angleBinding: Binding<Double> {
        Binding(
            get: { viewModel.state.background.gradientAngle ?? 135 },
            set: { angle in updateBackground { $0.gradientAngle = angle } }
        )
    }

    private var blurBackgroundControls: some View {
        QreataLabeledSlider(QreataL10n.tr("effects.blurStrength"),
                             valueText: "\(Int(viewModel.state.background.blurAmount ?? 20))",
                             value: blurBinding, in: 5...50, step: 1)
    }

    private var blurBinding: Binding<Double> {
        Binding(
            get: { viewModel.state.background.blurAmount ?? 20 },
            set: { amount in updateBackground { $0.blurAmount = amount } }
        )
    }

    private func commitSolidHex() {
        let normalized = solidHexInput.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard normalized.range(of: "^#[0-9A-F]{6}$", options: .regularExpression) != nil else {
            solidHexInput = (viewModel.state.background.color ?? "#000000").uppercased()
            return
        }
        solidHexInput = normalized
        updateBackground { $0.color = normalized }
    }

    private var imageBackgroundControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let imageURL = BackgroundImageReference.resolve(
                viewModel.state.background.imageUrl, projectURL: viewModel.projectURL
            ), imageURL.isFileURL, let image = NSImage(contentsOf: imageURL) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(maxWidth: .infinity, minHeight: 92, maxHeight: 92)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                    .overlay(alignment: .bottomLeading) {
                        Text(imageURL.deletingPathExtension().lastPathComponent)
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(.black.opacity(0.62))
                            .clipShape(Capsule())
                            .padding(8)
                    }

                HStack(spacing: 8) {
                    Button(QreataL10n.tr("effects.replacePhoto"), action: choosePhoto)
                        .buttonStyle(.qreataSecondary)
                    Button(QreataL10n.tr("effects.removePhoto"), action: removePhoto)
                        .buttonStyle(.qreataSecondary)
                }
            } else {
                Button(action: choosePhoto) {
                    Label(QreataL10n.tr("effects.choosePhoto"), systemImage: "photo.badge.plus")
                }
                .buttonStyle(.qreataPrimary)

                Text(QreataL10n.tr("effects.photoStoredInProject"))
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.Light.textMuted)
            }
        }
    }

    private func choosePhoto() {
        let panel = NSOpenPanel()
        panel.title = QreataL10n.tr("effects.choosePhoto")
        panel.prompt = QreataL10n.tr("effects.selectPhoto")
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        guard panel.runModal() == .OK, let sourceURL = panel.url else { return }
        do {
            let previous = viewModel.state.background.imageUrl
            let reference = try BackgroundPhotoStore.importPhoto(from: sourceURL, into: viewModel.projectURL)
            updateBackground { $0.imageUrl = reference }
            try? BackgroundPhotoStore.removeManagedPhoto(previous, from: viewModel.projectURL)
        } catch {
            photoError = error.localizedDescription
        }
    }

    private func removePhoto() {
        let previous = viewModel.state.background.imageUrl
        updateBackground { $0.imageUrl = nil }
        do {
            try BackgroundPhotoStore.removeManagedPhoto(previous, from: viewModel.projectURL)
        } catch {
            photoError = error.localizedDescription
        }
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
    /// device RGB space.
    var hexString: String {
        guard let ns = NSColor(self).usingColorSpace(.deviceRGB) else { return "" }
        let r = Int(round(ns.redComponent * 255))
        let g = Int(round(ns.greenComponent * 255))
        let b = Int(round(ns.blueComponent * 255))
        return String(format: "#%02x%02x%02x", r, g, b)
    }
}
