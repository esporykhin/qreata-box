import AppKit
import EditModel
import SwiftUI

/// Segment track: rounded blocks for each edit segment plus the two outer trim handles.
/// Split out of `TimelineView` — bindings/actions moved verbatim, only the trim-handle
/// width and lane height changed to match the new visual spec (8pt handles / 56pt lane).
/// `selectedSegmentID` stays a binding owned by `TimelineView` since its toolbar (delete
/// button) and keyboard shortcut also read/act on it.
struct SegmentLane: View {
    @ObservedObject var viewModel: EditorViewModel
    let geometry: TimelineGeometry
    @Binding var selectedSegmentID: String?

    @State private var isHoveringLeadingTrimHandle = false
    @State private var isHoveringTrailingTrimHandle = false

    static let trackHeight: CGFloat = 56
    /// Trim handle hit-zone width — 8pt per the direct-manipulation spec (zoom badges use
    /// a separate, slightly wider `ZoomLane.zoomEdgeHitWidth`).
    private static let handleWidth: CGFloat = 8
    /// Visual inset applied to each drawn segment rect so adjoining blocks read as
    /// separated by a ~2pt gap, without touching `TimelineGeometry`'s pixel math.
    private static let segmentGapInset: CGFloat = 1

    /// Segments as rounded blocks with a subtle vertical accent gradient; the selected
    /// segment renders brighter with a white border. A 1pt inset on each rect (drawn,
    /// not geometric) reads as a ~2pt gap between adjoining blocks.
    var body: some View {
        let rects = geometry.segmentRects(segments: viewModel.state.segments, height: Self.trackHeight)
        return ZStack(alignment: .topLeading) {
            ForEach(rects, id: \.id) { item in
                let isSelected = selectedSegmentID == item.id
                RoundedRectangle(cornerRadius: Theme.Radius.segment, style: .continuous)
                    .fill(segmentGradient(selected: isSelected))
                    .frame(width: max(item.rect.width - Self.segmentGapInset * 2, 1), height: item.rect.height)
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.segment, style: .continuous)
                            .stroke(Color.white.opacity(isSelected ? 0.9 : 0), lineWidth: 1.5)
                    )
                    .position(x: item.rect.midX, y: item.rect.midY)
                    .onTapGesture { selectedSegmentID = item.id }
            }
            if let first = rects.first {
                trimHandle(edge: .leading, x: first.rect.minX, height: first.rect.height,
                          geometry: geometry, isSegmentSelected: selectedSegmentID == first.id)
            }
            if let last = rects.last {
                trimHandle(edge: .trailing, x: last.rect.maxX, height: last.rect.height,
                          geometry: geometry, isSegmentSelected: selectedSegmentID == last.id)
            }
        }
        .frame(height: Self.trackHeight)
    }

    /// Subtle rose→orange brand gradient (mirrors the web app's
    /// `linear-gradient(135deg, #f43f5e 0%, #fb923c 100%)`), dimmed further when the
    /// segment isn't selected.
    private func segmentGradient(selected: Bool) -> LinearGradient {
        let opacity: Double = selected ? 0.9 : 0.5
        let colors = [Theme.accent.opacity(opacity), Theme.accentSecondary.opacity(opacity)]
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// Draggable handle at the outer edge of the very first/last segment. Only the
    /// overall clip start/end are trimmable this way — trimming an interior segment
    /// boundary would require also moving its neighbor, which is out of scope here.
    ///
    /// The hit zone (`Self.handleWidth`, 8pt — kept wide enough to grab comfortably) is
    /// always active; the visible grip — two short vertical lines, like a standard resize
    /// grabber — only renders while hovering or while the handle's own segment is
    /// selected, so the timeline doesn't default to two permanent solid white bars at
    /// every edge. `.onHover` also pushes/pops `NSCursor.resizeLeftRight` for direct
    /// feedback that the edge is draggable.
    private func trimHandle(edge: HorizontalEdge, x: CGFloat, height: CGFloat,
                            geometry: TimelineGeometry, isSegmentSelected: Bool) -> some View {
        let isHovering = edge == .leading ? isHoveringLeadingTrimHandle : isHoveringTrailingTrimHandle
        let showGrip = isHovering || isSegmentSelected

        return ZStack {
            Color.clear
            if showGrip {
                HStack(spacing: 2) {
                    Rectangle().fill(Color.white.opacity(0.9)).frame(width: 1.5)
                    Rectangle().fill(Color.white.opacity(0.9)).frame(width: 1.5)
                }
                .frame(height: min(height, 20))
            }
        }
        .frame(width: Self.handleWidth, height: height)
        .contentShape(Rectangle())
        .position(x: x, y: height / 2)
        .onHover { hovering in
            if edge == .leading {
                isHoveringLeadingTrimHandle = hovering
            } else {
                isHoveringTrailingTrimHandle = hovering
            }
            if hovering { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
        }
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(TimelineView.trackCoordinateSpace))
                .onChanged { value in applyTrim(edge: edge, dragX: value.location.x, geometry: geometry) }
        )
    }

    /// Converts a drag's pixel x (in track coordinates) into a new source-time
    /// boundary and applies it via `trimSegment`.
    ///
    /// `trimSegment` takes SOURCE times, but the drag happens in edited-pixel space.
    /// `geometry.editedTime(forX:)` gives the edited-timeline time under the cursor;
    /// `Timeline.sourceTime(forEdited:in:)` then walks the *current* segment list and
    /// resolves that edited time to the source time inside whichever segment covers
    /// it. For the leading handle (start of the first segment) and the trailing
    /// handle (end of the last segment) that segment is always the one being
    /// trimmed, so the resolved source time is exactly the new start/end to apply.
    private func applyTrim(edge: HorizontalEdge, dragX: CGFloat, geometry: TimelineGeometry) {
        let segments = viewModel.state.segments
        let editedTime = geometry.editedTime(forX: dragX)
        let sourceTime = Timeline.sourceTime(forEdited: editedTime, in: segments)
        switch edge {
        case .leading:
            guard let first = segments.first else { return }
            viewModel.trimSegment(id: first.id, newStart: sourceTime, newEnd: first.end)
        case .trailing:
            guard let last = segments.last else { return }
            viewModel.trimSegment(id: last.id, newStart: last.start, newEnd: sourceTime)
        }
    }
}
