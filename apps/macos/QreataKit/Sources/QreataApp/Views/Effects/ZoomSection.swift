import EditModel
import SwiftUI

/// "Zoom" effects-panel card: the list of zoom regions plus controls for whichever one
/// is selected. Split out of `EffectsPanelView` — bindings/actions moved verbatim, only
/// wrapped in the new card styling.
struct ZoomSection: View {
    @ObservedObject var viewModel: EditorViewModel
    @State private var automationMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Theme.sectionHeader("Zoom", icon: "plus.magnifyingglass")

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
                HStack {
                    Button("Добавить zoom") { viewModel.isCreatingZoom = true }
                        .buttonStyle(.qreataSecondary)
                    Button(action: addZoomsForClicks) {
                        Label("По кликам", systemImage: "cursorarrow.click")
                    }
                    .buttonStyle(.qreataSecondary)
                    .disabled(viewModel.cursorTimeline.events.isEmpty)
                    .help("Расставить зумы по записанным кликам")
                }
            }

            if let automationMessage {
                Text(automationMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .qreataSectionCard()
    }

    private func addZoomsForClicks() {
        let count = viewModel.addZoomsForRecordedClicks()
        automationMessage = count == 0
            ? "Новых мест для зума не найдено"
            : "Добавлено зумов: \(count)"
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
}
