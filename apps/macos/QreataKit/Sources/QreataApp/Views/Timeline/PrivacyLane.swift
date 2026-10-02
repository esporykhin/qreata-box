import EditModel
import SwiftUI

/// Each region has its own row: overlapping intervals remain independently editable.
struct PrivacyLane: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var player: PlayerController
    let geometry: TimelineGeometry
    @State private var original: PrivacyRegion?
    static let rowHeight: CGFloat = 28
    static func height(count: Int) -> CGFloat { CGFloat(min(4, max(1, count))) * (rowHeight + 4) - 4 }

    var body: some View {
        ScrollView(.vertical) {
        VStack(spacing: 4) {
            ForEach(Array(viewModel.previewPrivacyRegions.enumerated()), id: \.element.id) { index, region in
                row(region, index: index)
            }
            if viewModel.previewPrivacyRegions.isEmpty {
                Text(QreataL10n.tr("privacy.emptyLane")).font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: Self.rowHeight, alignment: .leading)
            }
        }
        }.frame(height: Self.height(count: viewModel.previewPrivacyRegions.count))
            .onDisappear { viewModel.finishPrivacyDrag() }
    }
    private func row(_ region: PrivacyRegion, index: Int) -> some View {
        let start = Timeline.editedTime(forSource: region.start, in: viewModel.state.segments)
        let end = Timeline.editedTime(forSource: region.end ?? viewModel.manifest.durationSeconds, in: viewModel.state.segments)
        let selected = viewModel.selectedPrivacyRegionID == region.id
        let width = max(30, geometry.x(forEdited: end) - geometry.x(forEdited: start))
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 6).fill(Color.gray.opacity(0.07))
            if end > start {
                ZStack {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Theme.accent.opacity(selected ? 0.8 : 0.38))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.accent, lineWidth: selected ? 2 : 0))
                        .contentShape(Rectangle())
                        .onTapGesture { select(region); player.seek(toEdited: start) }
                        .gesture(drag(region, operation: .move))
                    if width > 48 {
                        Text("\(index + 1) · \(String(format: "%.1f", end - start))s")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(selected ? .white : Theme.Light.textPrimary)
                            .lineLimit(1).allowsHitTesting(false)
                    }
                    HStack(spacing: 0) {
                        handle(region, operation: .start)
                        Spacer(minLength: 2)
                        handle(region, operation: .end)
                    }
                }.frame(width: width, height: Self.rowHeight)
                    .offset(x: geometry.x(forEdited: start))
                    .help(QreataL10n.tr("privacy.timelineHint"))
            }
        }.frame(height: Self.rowHeight)
    }
    private func handle(_ region: PrivacyRegion, operation: PrivacyEditingMath.TimeDrag) -> some View {
        Capsule().fill(Color.white.opacity(0.9)).frame(width: 2, height: 14)
            .frame(width: 12, height: Self.rowHeight).contentShape(Rectangle())
            .horizontalResizeCursor().gesture(drag(region, operation: operation))
    }
    private func select(_ region: PrivacyRegion) {
        player.pause(); viewModel.selectPrivacyRegion(region.id)
    }
    private func drag(_ region: PrivacyRegion, operation: PrivacyEditingMath.TimeDrag) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(TimelineView.trackCoordinateSpace))
            .onChanged { value in
                if original == nil { original = region; select(region) }
                guard let original else { return }
                let delta = Double(value.translation.width / max(1, geometry.width)) * geometry.editedDuration
                let next = PrivacyEditingMath.timing(original, drag: operation, delta: delta,
                    segments: viewModel.state.segments, minimum: 1 / Double(max(1, viewModel.manifest.fps)))
                viewModel.privacyDraft = next
                let start = Timeline.editedTime(forSource: next.start, in: viewModel.state.segments)
                let end = Timeline.editedTime(forSource: next.end ?? viewModel.manifest.durationSeconds, in: viewModel.state.segments)
                player.seek(toEdited: operation == .end ? max(start, end - 1 / Double(max(1, viewModel.manifest.fps))) : start,
                            precise: false)
            }.onEnded { _ in
                viewModel.finishPrivacyDrag(); original = nil
                player.seek(toEdited: viewModel.playheadEdited)
            }
    }
}
