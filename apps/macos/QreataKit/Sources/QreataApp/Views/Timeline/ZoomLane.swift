import AppKit
import EditModel
import SwiftUI

/// Zoom-badge row: draggable amber pills for each zoom region, plus the tap/drag-to-seek
/// + drag-to-create-region layer behind them. Split out of `TimelineView` — bindings/
/// actions moved verbatim, only the lane height changed to match the new visual spec
/// (22pt). All the drag state here (`zoomDragStartRegion`, `isCreatingZoomDrag`,
/// scrub-in-flight flags, …) is self-contained to this row's own gestures, so unlike
/// `SegmentLane.selectedSegmentID` it doesn't need to be a binding to `TimelineView`.
struct ZoomLane: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var player: PlayerController
    let geometry: TimelineGeometry

    /// Whether playback was running when a playhead scrub began — remembered so
    /// scrubbing can pause playback for the duration of the drag and resume it
    /// afterwards. See `TimelineView.playheadLine` for why this is needed.
    @State private var wasPlayingBeforeScrub = false
    @State private var isScrubbingPlayhead = false

    /// The dragged zoom region's values as of the moment its drag began — every
    /// `onChanged` recomputes the new start/end from THIS frozen snapshot plus the total
    /// drag delta (`value.location` vs `value.startLocation`, both from the same
    /// `DragGesture`), rather than compounding incremental deltas onto the live value.
    /// Mirrors `PreviewPlayerView`'s `cameraDragStartPercent` pattern. `nil` when no zoom
    /// drag (move or resize) is in flight.
    @State private var zoomDragStartRegion: ZoomRegion?

    /// Drag-to-create-zoom-region state: `zoomCreateDragStart`/`zoomCreateDragCurrent`
    /// (both track-coordinate x's) drive the live rubber-band rect while
    /// `isCreatingZoomDrag` is true; see `rulerSeekLayer`'s gesture for the mode switch
    /// between playhead scrub and zoom-region creation.
    @State private var isCreatingZoomDrag = false
    @State private var zoomCreateDragStart: CGFloat?
    @State private var zoomCreateDragCurrent: CGFloat?

    static let badgeHeight: CGFloat = 22
    /// Visual inset applied to each drawn badge rect so adjoining blocks read as
    /// separated by a ~2pt gap, without touching `TimelineGeometry`'s pixel math.
    private static let segmentGapInset: CGFloat = 1
    /// Zoom-badge edge resize hit zone width, and the minimum rendered badge width before
    /// its duration label is shown (avoids cramming text into a sliver).
    private static let zoomEdgeHitWidth: CGFloat = 8
    private static let zoomDurationLabelMinWidth: CGFloat = 24
    /// Minimum drag distance (in track-coordinate points) before an empty-zoom-lane drag
    /// commits to creating a region rather than being treated as a playhead-seeking tap.
    private static let zoomCreateMinDragPx: CGFloat = 4

    /// Zoom regions as small amber pills sitting above the segment track. This row also
    /// doubles as the "ruler": `rulerSeekLayer` sits behind the badges (drawn first, so
    /// badges — drawn after, on top — still win their own tap area and keep selecting
    /// the region; see that view's doc comment for why this row and not `SegmentLane`
    /// owns tap/drag-to-seek).
    var body: some View {
        let rects = geometry.zoomBadgeRects(regions: viewModel.state.zoomRegions,
                                            segments: viewModel.state.segments, height: Self.badgeHeight)
        return ZStack(alignment: .topLeading) {
            rulerSeekLayer(geometry: geometry)

            ForEach(rects, id: \.id) { item in
                if let region = viewModel.state.zoomRegions.first(where: { $0.id == item.id }) {
                    zoomBadge(region: region, rect: item.rect, geometry: geometry)
                }
            }

            zoomCreateRubberBand
        }
        .frame(height: Self.badgeHeight)
    }

    /// Live translucent-amber preview of the region being drawn by an in-flight
    /// empty-lane drag — see `rulerSeekLayer`'s gesture. Purely decorative (no hit
    /// testing) and drawn above the badges so it stays visible while dragging over one.
    private var zoomCreateRubberBand: some View {
        Group {
            if isCreatingZoomDrag, let start = zoomCreateDragStart, let current = zoomCreateDragCurrent {
                let minX = min(start, current)
                let maxX = max(start, current)
                Rectangle()
                    .fill(Theme.amber.opacity(0.35))
                    .overlay(Rectangle().stroke(Theme.amber.opacity(0.9), lineWidth: 1))
                    .frame(width: max(maxX - minX, 1), height: Self.badgeHeight)
                    .position(x: (minX + maxX) / 2, y: Self.badgeHeight / 2)
            }
        }
        .allowsHitTesting(false)
    }

    /// A zoom region rendered as a draggable amber badge: the body moves the whole region
    /// (preserving duration), the two edges resize it, and — when the resulting rect is
    /// wide enough — its duration is shown as a small monospaced label. Selected badges
    /// get a brighter fill, a white border, and visible edge-grip handles (both edges are
    /// always hit-testable for resize; the visible grip lines only render when selected,
    /// matching the segment trim handles' hover/selection-revealed style below).
    private func zoomBadge(region: ZoomRegion, rect: CGRect, geometry: TimelineGeometry) -> some View {
        let isSelected = viewModel.selectedZoomRegionID == region.id
        let width = max(rect.width - Self.segmentGapInset * 2, 2)
        let duration = region.endTime - region.startTime

        return ZStack {
            Capsule(style: .continuous)
                .fill(isSelected ? Theme.amber : Theme.amber.opacity(0.55))
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(Color.white.opacity(isSelected ? 0.9 : 0), lineWidth: 1.5)
                )
                .contentShape(Capsule())
                .onTapGesture { viewModel.selectedZoomRegionID = region.id }
                .gesture(zoomBodyDragGesture(region: region, geometry: geometry))

            if width >= Self.zoomDurationLabelMinWidth {
                Text(formatZoomDuration(duration))
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.black.opacity(0.75))
                    .lineLimit(1)
                    .allowsHitTesting(false)
            }

            HStack {
                zoomEdgeHandle(edge: .leading, region: region, geometry: geometry, visible: isSelected)
                Spacer(minLength: 0)
                zoomEdgeHandle(edge: .trailing, region: region, geometry: geometry, visible: isSelected)
            }
        }
        .frame(width: width, height: rect.height)
        .position(x: rect.midX, y: rect.midY)
    }

    /// Moves the whole region: drag delta (px → edited seconds, via `geometry`) is
    /// converted to a source-time shift by `ZoomDragMath.move`, applied to the frozen
    /// `zoomDragStartRegion` snapshot — never compounded onto the live value, which would
    /// drift/overshoot as `updateZoomRegion` re-renders mid-drag.
    private func zoomBodyDragGesture(region: ZoomRegion, geometry: TimelineGeometry) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named(TimelineView.trackCoordinateSpace))
            .onChanged { value in
                let start = beginZoomDragIfNeeded(region: region)
                let deltaEdited = geometry.editedTime(forX: value.location.x) - geometry.editedTime(forX: value.startLocation.x)
                let (newStart, newEnd) = ZoomDragMath.move(startTime: start.startTime, endTime: start.endTime,
                                                           deltaEditedSeconds: deltaEdited,
                                                           segments: viewModel.state.segments)
                viewModel.updateZoomRegion(id: region.id) { $0.startTime = newStart; $0.endTime = newEnd }
            }
            .onEnded { _ in zoomDragStartRegion = nil }
    }

    private enum ZoomEdge { case leading, trailing }

    /// An 8pt-wide resize hit zone at one edge of a zoom badge; renders a thin visible
    /// grip line only while `visible` (selected), same rationale as the segment trim
    /// handles. Always hit-testable regardless of `visible` so a resize can start the
    /// instant the badge becomes selected (drag begin selects it — see
    /// `beginZoomDragIfNeeded`).
    private func zoomEdgeHandle(edge: ZoomEdge, region: ZoomRegion, geometry: TimelineGeometry,
                                visible: Bool) -> some View {
        ZStack {
            Color.clear
            if visible {
                Rectangle().fill(Color.white.opacity(0.9)).frame(width: 2)
            }
        }
        .frame(width: Self.zoomEdgeHitWidth)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
        }
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(TimelineView.trackCoordinateSpace))
                .onChanged { value in
                    let start = beginZoomDragIfNeeded(region: region)
                    let deltaEdited = geometry.editedTime(forX: value.location.x) - geometry.editedTime(forX: value.startLocation.x)
                    let resized: (startTime: Double, endTime: Double)
                    switch edge {
                    case .leading:
                        resized = ZoomDragMath.resizeStart(startTime: start.startTime, endTime: start.endTime,
                                                           deltaEditedSeconds: deltaEdited,
                                                           segments: viewModel.state.segments)
                    case .trailing:
                        resized = ZoomDragMath.resizeEnd(startTime: start.startTime, endTime: start.endTime,
                                                         deltaEditedSeconds: deltaEdited,
                                                         segments: viewModel.state.segments)
                    }
                    viewModel.updateZoomRegion(id: region.id) {
                        $0.startTime = resized.startTime
                        $0.endTime = resized.endTime
                    }
                }
                .onEnded { _ in zoomDragStartRegion = nil }
        )
    }

    /// Freezes `zoomDragStartRegion` on the first `onChanged` of a zoom-badge drag
    /// (move or resize) and selects the region — dragging an unselected badge selects it
    /// immediately, matching direct-manipulation tools like Screen Studio. Returns the
    /// frozen snapshot (capturing it here, rather than at the call site, keeps
    /// `zoomBodyDragGesture`/`zoomEdgeHandle` from needing to duplicate the "is this the
    /// first change event" check).
    private func beginZoomDragIfNeeded(region: ZoomRegion) -> ZoomRegion {
        if let existing = zoomDragStartRegion, existing.id == region.id {
            return existing
        }
        zoomDragStartRegion = region
        viewModel.selectedZoomRegionID = region.id
        return region
    }

    private func formatZoomDuration(_ seconds: Double) -> String {
        String(format: "%.1fс", seconds)
    }

    /// Tap-or-drag-to-seek layer spanning this row's full width, doubling as both "empty
    /// strip area" seeking and the playhead's drag handle. Diagnosed root cause of a bug
    /// where clicking a segment (especially right after a split, when the playhead sits
    /// exactly on the new segment boundary) failed to select it: the playhead's own
    /// full-height `DragGesture(minimumDistance: 0)` was a ZStack sibling drawn on top of
    /// `SegmentLane`, so any tap near the playhead's x — which a just-split segment's
    /// boundary always is — was claimed by that drag gesture instead of the segment's own
    /// `.onTapGesture`. Fix: the playhead's visual line (`TimelineView.playheadLine`) is
    /// purely decorative (`allowsHitTesting(false)`, no gesture at all) and never overlaps
    /// `SegmentLane`'s own taps; all seek/scrub interaction lives here, in this row, which
    /// `SegmentLane` never shares space with.
    ///
    /// The same gesture also drives drag-to-create-zoom-region: it starts in scrub mode
    /// (mirroring a plain click, which just seeks), and switches to zoom-create mode the
    /// moment the drag travels past `zoomCreateMinDragPx` — at which point any in-progress
    /// scrub is cancelled (playback resumes if it was running) and a live rubber-band rect
    /// tracks the drag instead. Releasing below the threshold behaves like a tap: the seek
    /// from `onChanged` already landed, and release additionally deselects any selected
    /// zoom region (badges keep their own tap gesture to select/reselect). Releasing past
    /// the threshold converts the dragged edited-pixel range into source time (via
    /// `Timeline.sourceTime(forEdited:in:)`, the same conversion `ZoomDragMath` uses) and
    /// asks the view model to create the region; a rejection (overlap/too-short) surfaces
    /// through `viewModel.lastRejection` and the toast — never silently.
    private func rulerSeekLayer(geometry: TimelineGeometry) -> some View {
        Rectangle()
            .fill(Color.clear)
            .contentShape(Rectangle())
            .frame(height: Self.badgeHeight)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(TimelineView.trackCoordinateSpace))
                    .onChanged { value in
                        let distance = abs(value.location.x - value.startLocation.x)
                        if !isCreatingZoomDrag && distance >= Self.zoomCreateMinDragPx {
                            isCreatingZoomDrag = true
                            if isScrubbingPlayhead {
                                isScrubbingPlayhead = false
                                if wasPlayingBeforeScrub { player.play() }
                            }
                        }

                        if isCreatingZoomDrag {
                            zoomCreateDragStart = value.startLocation.x
                            zoomCreateDragCurrent = value.location.x
                        } else {
                            if !isScrubbingPlayhead {
                                isScrubbingPlayhead = true
                                wasPlayingBeforeScrub = player.isPlaying
                                if player.isPlaying { player.pause() }
                            }
                            // Tolerant while the drag is in flight — see `PlayerController.seek(toEdited:precise:)`.
                            player.seek(toEdited: geometry.editedTime(forX: value.location.x), precise: false)
                        }
                    }
                    .onEnded { value in
                        if isCreatingZoomDrag {
                            let startEdited = geometry.editedTime(forX: value.startLocation.x)
                            let endEdited = geometry.editedTime(forX: value.location.x)
                            let segments = viewModel.state.segments
                            let startSource = Timeline.sourceTime(forEdited: startEdited, in: segments)
                            let endSource = Timeline.sourceTime(forEdited: endEdited, in: segments)
                            viewModel.createZoomRegion(sourceStart: min(startSource, endSource),
                                                       sourceEnd: max(startSource, endSource))
                            isCreatingZoomDrag = false
                            zoomCreateDragStart = nil
                            zoomCreateDragCurrent = nil
                        } else {
                            // Land on the exact released position — the in-flight seeks
                            // above were tolerant, so this replaces the last one with an
                            // exact-frame seek before resuming playback/settling.
                            player.seek(toEdited: geometry.editedTime(forX: value.location.x), precise: true)
                            isScrubbingPlayhead = false
                            if wasPlayingBeforeScrub { player.play() }
                            viewModel.selectedZoomRegionID = nil
                        }
                    }
            )
    }
}
