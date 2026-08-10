import AppKit
import EditModel
import SwiftUI

/// Right-panel effects editor: background, video framing, zoom regions, camera bubble,
/// and a disabled export placeholder — all driven through `EditorViewModel` operations.
/// Grouped into plain sections rather than tabs since the panel is meant to stay fully
/// visible in a single scroll, unlike the web app's tabbed layout.
public struct EffectsPanelView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var exportViewModel: ExportViewModel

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

    public init(viewModel: EditorViewModel, exportViewModel: ExportViewModel) {
        self.viewModel = viewModel
        self.exportViewModel = exportViewModel
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                backgroundSection
                sectionDivider
                videoSection
                sectionDivider
                zoomSection
                if viewModel.manifest.cameraFile != nil {
                    sectionDivider
                    cameraSection
                }
                sectionDivider
                exportSection
            }
            .padding(Theme.Spacing.md)
        }
        .frame(minWidth: 240)
        .background(Theme.sidebarBackground)
    }

    private var sectionDivider: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(height: 1)
    }

    // MARK: - Фон

    @ViewBuilder
    private var backgroundSection: some View {
        section("Фон") {
            Picker("", selection: backgroundTypeBinding) {
                Text("Цвет").tag(BackgroundType.solid)
                Text("Градиент").tag(BackgroundType.gradient)
                Text("Размытие").tag(BackgroundType.blur)
                Text("Изображение").tag(BackgroundType.image)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch viewModel.state.background.type {
            case .solid: solidBackgroundControls
            case .gradient: gradientBackgroundControls
            case .blur: blurBackgroundControls
            case .image: imageBackgroundControls
            }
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
            ColorPicker("Свой цвет", selection: Binding(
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
                Text("Угол")
                Slider(value: angleBinding, in: 0...360, step: 1)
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
                Text("Сила размытия")
                Slider(value: blurBinding, in: 5...50, step: 1)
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
        .textFieldStyle(.roundedBorder)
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
    }

    private func updateBackground(_ mutate: (inout BackgroundState) -> Void) {
        var next = viewModel.state.background
        mutate(&next)
        viewModel.setBackground(next)
    }

    // MARK: - Видео

    private var videoSection: some View {
        section("Видео") {
            HStack {
                Text("Отступы")
                Slider(value: Binding(
                    get: { viewModel.state.videoPadding },
                    set: { viewModel.setPadding($0) }
                ), in: 0...100, step: 4)
                Text("\(Int(viewModel.state.videoPadding))")
                    .monospacedDigit()
                    .frame(width: 30, alignment: .trailing)
            }
            HStack {
                Text("Скругление")
                Slider(value: Binding(
                    get: { viewModel.state.videoBorderRadius },
                    set: { viewModel.setRadius($0) }
                ), in: 0...48, step: 2)
                Text("\(Int(viewModel.state.videoBorderRadius))")
                    .monospacedDigit()
                    .frame(width: 30, alignment: .trailing)
            }
        }
    }

    // MARK: - Zoom

    @ViewBuilder
    private var zoomSection: some View {
        section("Zoom") {
            ForEach(viewModel.state.zoomRegions) { region in
                zoomRegionRow(region)
            }

            if let selectedRegion = viewModel.state.zoomRegions.first(where: { $0.id == viewModel.selectedZoomRegionID }) {
                selectedZoomRegionControls(selectedRegion)
            }

            if viewModel.isCreatingZoom {
                Text("Кликните по превью, чтобы задать точку фокуса")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Button("Добавить zoom") { viewModel.isCreatingZoom = true }
                    .buttonStyle(.qreataSecondary)
            }
        }
    }

    private func zoomRegionRow(_ region: ZoomRegion) -> some View {
        HStack {
            Button {
                viewModel.selectedZoomRegionID = viewModel.selectedZoomRegionID == region.id ? nil : region.id
            } label: {
                Text("\(formatTime(region.startTime)) – \(formatTime(region.endTime))")
                    .fontWeight(viewModel.selectedZoomRegionID == region.id ? .semibold : .regular)
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                viewModel.removeZoomRegion(id: region.id)
                if viewModel.selectedZoomRegionID == region.id { viewModel.selectedZoomRegionID = nil }
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.plain)
        }
    }

    private func selectedZoomRegionControls(_ region: ZoomRegion) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Начало")
                Slider(value: zoomStartBinding(region), in: 0...maxDurationSeconds, step: 0.1)
                Text(formatTimeWithTenths(currentZoomRegion(region).startTime))
                    .monospacedDigit()
                    .frame(width: 52, alignment: .trailing)
            }
            HStack {
                Text("Длительность")
                Slider(value: zoomDurationBinding(region), in: 0.5...10, step: 0.1)
                Text(formatTimeWithTenths(zoomDurationBinding(region).wrappedValue))
                    .monospacedDigit()
                    .frame(width: 52, alignment: .trailing)
            }
            HStack {
                Text("Zoom")
                Slider(value: zoomRegionBinding(region.id, \.zoom), in: 1.2...4.0, step: 0.1)
                Text(String(format: "%.1f", region.zoom))
                    .monospacedDigit()
                    .frame(width: 30, alignment: .trailing)
            }
            HStack {
                Text("Вход")
                Slider(value: zoomRegionBinding(region.id, \.easeIn), in: 0...1, step: 0.1)
            }
            HStack {
                Text("Выход")
                Slider(value: zoomRegionBinding(region.id, \.easeOut), in: 0...1, step: 0.1)
            }
        }
        .padding(.leading, 8)
    }

    /// The region's live value from `viewModel.state`, falling back to the (possibly
    /// stale, from a prior render) `region` snapshot passed into `selectedZoomRegionControls`
    /// if it's somehow no longer present (e.g. mid-removal).
    private func currentZoomRegion(_ region: ZoomRegion) -> ZoomRegion {
        viewModel.state.zoomRegions.first(where: { $0.id == region.id }) ?? region
    }

    /// Total recording duration — the upper bound for both where a zoom region can start
    /// and (indirectly, via the duration slider's clamp) where it can end. Falls back to a
    /// tiny positive range so the slider never gets a degenerate `0...0` bound.
    private var maxDurationSeconds: Double {
        max(viewModel.manifest.durationSeconds, 0.1)
    }

    /// Moving the start time preserves the region's current duration (shifts the whole
    /// region) rather than leaving `endTime` fixed (which would also change duration) —
    /// the duration slider is the dedicated control for that. SOURCE time units, same as
    /// `ZoomRegion.startTime`/`endTime` everywhere else.
    private func zoomStartBinding(_ region: ZoomRegion) -> Binding<Double> {
        Binding(
            get: { currentZoomRegion(region).startTime },
            set: { newStart in
                let duration = currentZoomRegion(region).endTime - currentZoomRegion(region).startTime
                viewModel.updateZoomRegion(id: region.id) {
                    $0.startTime = newStart
                    $0.endTime = newStart + duration
                }
            }
        )
    }

    /// Adjusts `endTime` only (start stays put), clamped so the region can never extend
    /// past the recording's total duration. `ZoomOperations.update` still separately
    /// rejects the result if it would overlap a neighboring region or fall below the
    /// minimum region length — that rejection is a no-op here (the slider visually moves,
    /// but the stored region doesn't change) rather than a special case, same as every
    /// other zoom-region mutation in this panel.
    private func zoomDurationBinding(_ region: ZoomRegion) -> Binding<Double> {
        Binding(
            get: {
                let current = currentZoomRegion(region)
                return current.endTime - current.startTime
            },
            set: { newDuration in
                viewModel.updateZoomRegion(id: region.id) {
                    $0.endTime = min($0.startTime + newDuration, viewModel.manifest.durationSeconds)
                }
            }
        )
    }

    private func zoomRegionBinding(_ id: String, _ keyPath: WritableKeyPath<ZoomRegion, Double>) -> Binding<Double> {
        Binding(
            get: { viewModel.state.zoomRegions.first(where: { $0.id == id })?[keyPath: keyPath] ?? 0 },
            set: { value in viewModel.updateZoomRegion(id: id) { $0[keyPath: keyPath] = value } }
        )
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// `mm:ss.d` — one decimal place, matching the 0.1s step of the start/duration
    /// sliders above.
    private func formatTimeWithTenths(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let total = Int(clamped)
        let tenths = min(9, Int(((clamped - Double(total)) * 10).rounded()))
        return String(format: "%d:%02d.%d", total / 60, total % 60, tenths)
    }

    // MARK: - Камера

    private var cameraSection: some View {
        section("Камера") {
            Toggle("Включить", isOn: cameraEnabledBinding)

            if let camera = viewModel.state.cameraLayer, camera.enabled {
                Picker("Форма", selection: cameraShapeBinding) {
                    Text("Кружок").tag(CameraShape.circle)
                    Text("Скругл.").tag(CameraShape.rounded)
                    Text("Прямоугольник").tag(CameraShape.square)
                }
                .pickerStyle(.segmented)

                HStack {
                    Text("Размер")
                    Slider(value: cameraSizeBinding, in: 5...50, step: 1)
                    Text("\(Int(camera.size))")
                        .monospacedDigit()
                        .frame(width: 30, alignment: .trailing)
                }

                Text("Перетащите кружочек на превью")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button("Скрыть на этом участке", action: hideCameraOnCurrentSegment)
                    .buttonStyle(.qreataSecondary)
                    .disabled(currentSegmentRange == nil)
            }
        }
    }

    private var cameraEnabledBinding: Binding<Bool> {
        Binding(
            get: { viewModel.state.cameraLayer?.enabled ?? false },
            set: { enabled in updateCameraLayer { $0.enabled = enabled } }
        )
    }

    private var cameraShapeBinding: Binding<CameraShape> {
        Binding(
            get: { viewModel.state.cameraLayer?.shape ?? .circle },
            set: { shape in updateCameraLayer { $0.shape = shape } }
        )
    }

    private var cameraSizeBinding: Binding<Double> {
        Binding(
            get: { viewModel.state.cameraLayer?.size ?? 20 },
            set: { size in updateCameraLayer { $0.size = size } }
        )
    }

    /// Applies `mutate` to the current camera layer, creating a default one first if
    /// none exists yet (e.g. the very first time the toggle is switched on), then
    /// clamps and commits.
    private func updateCameraLayer(_ mutate: (inout CameraLayer) -> Void) {
        var layer = viewModel.state.cameraLayer ?? CameraLayer(
            enabled: false, shape: .circle, x: 50, y: 50, size: 20, hiddenRanges: [])
        mutate(&layer)
        viewModel.setCameraLayer(CameraLayerLogic.clamp(layer))
    }

    private var currentSegmentRange: TimeRange? {
        let t = viewModel.playheadSource
        guard let segment = viewModel.state.segments.first(where: { t >= $0.start && t <= $0.end }) else {
            return nil
        }
        return TimeRange(start: segment.start, end: segment.end)
    }

    private func hideCameraOnCurrentSegment() {
        guard let camera = viewModel.state.cameraLayer, let range = currentSegmentRange else { return }
        viewModel.setCameraLayer(CameraLayerLogic.toggleHidden(camera, range: range))
    }

    // MARK: - Экспорт

    private var exportSection: some View {
        section("Экспорт") {
            Button("Экспорт") {
                Task { await exportViewModel.start() }
            }
            .buttonStyle(.qreataSecondary)
            .disabled(isExporting)
        }
    }

    private var isExporting: Bool {
        if case .exporting = exportViewModel.phase { return true }
        return false
    }

    // MARK: - Section helper

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Theme.sectionHeader(title)
            content()
        }
    }
}

// MARK: - Color hex encoding

private extension Color {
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
