import AppKit
import EditModel
import SwiftUI

/// Segment/zoom-region timeline: a zoom-badge row above a segment track, a draggable
/// playhead spanning both, and a small toolbar (split / delete / undo / redo). All pixel
/// math is delegated to `TimelineGeometry`; this view only wires gestures to
/// `EditorViewModel`/`PlayerController` calls.
public struct TimelineView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var player: PlayerController

    /// Locally-selected segment, used only to enable/highlight the delete button.
    /// Unlike zoom-region selection (needed by the effects panel in Task 8), no other
    /// view depends on this, so it stays view-local rather than living on the VM.
    @State private var selectedSegmentID: String?

    /// Whether playback was running when a playhead scrub began — remembered so
    /// scrubbing can pause playback for the duration of the drag and resume it
    /// afterwards. See `playheadLine` for why this is needed.
    @State private var wasPlayingBeforeScrub = false
    @State private var isScrubbingPlayhead = false

    /// The dragged zoom region's values as of the moment its drag began — every
    /// `onChanged` recomputes the new start/end from THIS frozen snapshot plus the total
    /// drag delta (`value.location` vs `value.startLocation`, both from the same
    /// `DragGesture`), rather than compounding incremental deltas onto the live value.
    /// Mirrors `PreviewPlayerView`'s `cameraDragStartPercent` pattern. `nil` when no zoom
    /// drag (move or resize) is in flight.
    @State private var zoomDragStartRegion: ZoomRegion?
    @State private var isHoveringLeadingTrimHandle = false
    @State private var isHoveringTrailingTrimHandle = false

    /// Drag-to-create-zoom-region state: `zoomCreateDragStart`/`zoomCreateDragCurrent`
    /// (both track-coordinate x's) drive the live rubber-band rect while
    /// `isCreatingZoomDrag` is true; see `rulerSeekLayer`'s gesture for the mode switch
    /// between playhead scrub and zoom-region creation.
    @State private var isCreatingZoomDrag = false
    @State private var zoomCreateDragStart: CGFloat?
    @State private var zoomCreateDragCurrent: CGFloat?

    /// Rejection toast state, driven by `viewModel.rejectionSeq` — see `showRejectionToast`.
    @State private var toastMessage: String?
    @State private var toastHideTask: Task<Void, Never>?

    private static let badgeHeight: CGFloat = 16
    private static let trackHeight: CGFloat = 40
    private static let rowSpacing: CGFloat = 6
    /// Segment trim handle hit-zone width — 6pt per the direct-manipulation spec (zoom
    /// badges use a separate, slightly wider `zoomEdgeHitWidth`).
    private static let handleWidth: CGFloat = 6
    /// Visual inset applied to each drawn segment/badge rect so adjoining blocks read as
    /// separated by a ~2pt gap, without touching `TimelineGeometry`'s pixel math.
    private static let segmentGapInset: CGFloat = 1
    private static let trackCoordinateSpace = "qreata.timelineTrack"
    /// Zoom-badge edge resize hit zone width, and the minimum rendered badge width before
    /// its duration label is shown (avoids cramming text into a sliver).
    private static let zoomEdgeHitWidth: CGFloat = 8
    private static let zoomDurationLabelMinWidth: CGFloat = 24
    /// Minimum drag distance (in track-coordinate points) before an empty-zoom-lane drag
    /// commits to creating a region rather than being treated as a playhead-seeking tap.
    private static let zoomCreateMinDragPx: CGFloat = 4
    private static let toastAutoHide: Duration = .seconds(2)

    public init(viewModel: EditorViewModel, player: PlayerController) {
        self.viewModel = viewModel
        self.player = player
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            toolbar
            tracks
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.sm)
        .frame(minHeight: 88)
        .background(hiddenShortcuts)
        .background(Theme.sidebarBackground)
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.hairline).frame(height: 1)
        }
        .overlay(alignment: .top) {
            rejectionToast
        }
        .onChange(of: viewModel.rejectionSeq) {
            showRejectionToast()
        }
    }

    // MARK: - Rejection toast

    /// Small capsule shown above the timeline whenever a zoom operation is rejected
    /// (overlap or too-short interval) — see `EditorViewModel.lastRejection`. Driven off
    /// `rejectionSeq` rather than `lastRejection` directly, so two consecutive identical
    /// rejections (e.g. the user retries the exact same invalid drag twice) each restart
    /// the 2s auto-hide instead of the second one being a no-op `Published` reassignment.
    private var rejectionToast: some View {
        Group {
            if let toastMessage {
                Text(toastMessage)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Theme.danger)
                            .overlay(Capsule(style: .continuous).stroke(Theme.hairline, lineWidth: 1))
                    )
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .padding(.top, 4)
            }
        }
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.2), value: toastMessage)
    }

    private func showRejectionToast() {
        guard let message = viewModel.lastRejection else { return }
        toastHideTask?.cancel()
        toastMessage = message
        toastHideTask = Task {
            try? await Task.sleep(for: Self.toastAutoHide)
            guard !Task.isCancelled else { return }
            toastMessage = nil
        }
    }

    // MARK: - Toolbar

    private var toolbar: some View {
        HStack(spacing: Theme.Spacing.sm) {
            toolbarTextButton("Разделить", action: viewModel.splitAtPlayhead)

            toolbarTextButton("Удалить", action: deleteSelectedSegment)
                .disabled(!canDeleteSelectedSegment)

            Rectangle().fill(Theme.hairline).frame(width: 1, height: 14)

            Button {
                viewModel.undo()
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .buttonStyle(CircularSecondaryButtonStyle(diameter: 22))
            .disabled(!viewModel.canUndo)
            .help("Отменить")

            Button {
                viewModel.redo()
            } label: {
                Image(systemName: "arrow.uturn.forward")
            }
            .buttonStyle(CircularSecondaryButtonStyle(diameter: 22))
            .disabled(!viewModel.canRedo)
            .help("Повторить")

            Spacer()
        }
    }

    /// Compact toolbar action — smaller footprint than `SecondaryButtonStyle`, which is
    /// sized for full-width menu-bar/record-setup buttons rather than an inline toolbar.
    private func toolbarTextButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        .background(.quaternary)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
    }

    private var canDeleteSelectedSegment: Bool {
        guard let id = selectedSegmentID else { return false }
        return viewModel.state.segments.count > 1 && viewModel.state.segments.contains { $0.id == id }
    }

    private func deleteSelectedSegment() {
        guard let id = selectedSegmentID else { return }
        viewModel.deleteSegment(id: id)
        selectedSegmentID = nil
    }

    // MARK: - Tracks (badges + segments + playhead)

    private var tracks: some View {
        GeometryReader { proxy in
            let geometry = TimelineGeometry(editedDuration: viewModel.editedDuration, width: proxy.size.width)
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: Self.rowSpacing) {
                    zoomBadgeRow(geometry: geometry)
                    segmentTrack(geometry: geometry)
                }
                playheadLine(geometry: geometry, totalHeight: proxy.size.height)
            }
            .coordinateSpace(name: Self.trackCoordinateSpace)
        }
        .frame(height: Self.badgeHeight + Self.rowSpacing + Self.trackHeight)
    }

    /// Zoom regions as small amber pills sitting above the segment track. This row also
    /// doubles as the "ruler": `rulerSeekLayer` sits behind the badges (drawn first, so
    /// badges — drawn after, on top — still win their own tap area and keep selecting
    /// the region; see that view's doc comment for why this row and not `segmentTrack`
    /// owns tap/drag-to-seek).
    private func zoomBadgeRow(geometry: TimelineGeometry) -> some View {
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
        DragGesture(minimumDistance: 2, coordinateSpace: .named(Self.trackCoordinateSpace))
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
            DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.trackCoordinateSpace))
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
    /// `segmentTrack`, so any tap near the playhead's x — which a just-split segment's
    /// boundary always is — was claimed by that drag gesture instead of the segment's own
    /// `.onTapGesture`. Fix: the playhead's visual line (`playheadLine`) is now purely
    /// decorative (`allowsHitTesting(false)`, no gesture at all) and never overlaps
    /// `segmentTrack`'s own taps; all seek/scrub interaction moved up here, to this row,
    /// which `segmentTrack` never shares space with.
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
                DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.trackCoordinateSpace))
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
                            player.seek(toEdited: geometry.editedTime(forX: value.location.x))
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
                            isScrubbingPlayhead = false
                            if wasPlayingBeforeScrub { player.play() }
                            viewModel.selectedZoomRegionID = nil
                        }
                    }
            )
    }

    /// Segments as rounded blocks with a subtle vertical accent gradient; the selected
    /// segment renders brighter with a white border. A 1pt inset on each rect (drawn,
    /// not geometric) reads as a ~2pt gap between adjoining blocks.
    private func segmentTrack(geometry: TimelineGeometry) -> some View {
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
            DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.trackCoordinateSpace))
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

    // MARK: - Playhead

    /// Purely decorative — the triangle handle + vertical line marking the current
    /// playhead position. `allowsHitTesting(false)` and no gesture of its own: it used to
    /// carry the drag-to-scrub gesture directly (spanning the full track height as a
    /// `ZStack` sibling on top of `segmentTrack`), which meant it could sit right on top
    /// of a segment's tap target — most visibly right after a split, where the playhead
    /// sits exactly on the new segment boundary — and swallow that segment's selection
    /// tap. Scrubbing now lives entirely in `rulerSeekLayer` (see its doc comment), which
    /// this view never overlaps with `segmentTrack`, so segment taps can never be
    /// intercepted by playhead interaction again regardless of where the playhead is.
    private func playheadLine(geometry: TimelineGeometry, totalHeight: CGFloat) -> some View {
        let x = geometry.x(forEdited: viewModel.playheadEdited)
        return VStack(spacing: 0) {
            PlayheadTriangle()
                .fill(Color.white)
                .frame(width: 10, height: 6)
            Rectangle()
                .fill(Color.white)
                .frame(width: 2, height: max(totalHeight - 6, 0))
        }
        .frame(width: 10, height: totalHeight, alignment: .top)
        .position(x: x, y: totalHeight / 2)
        .allowsHitTesting(false)
    }

    // MARK: - Keyboard shortcuts

    /// Zero-size hidden buttons carry the timeline's keyboard shortcuts (Space/play
    /// lives on the transport bar in `EditorWindowView`). `.keyboardShortcut` on an
    /// invisible button is the SwiftUI idiom that reliably reaches window-level key
    /// handling on macOS without a custom `NSEvent` monitor.
    private var hiddenShortcuts: some View {
        Group {
            Button("", action: viewModel.splitAtPlayhead)
                .keyboardShortcut("s", modifiers: [])
            Button("", action: deleteSelectedSegment)
                .keyboardShortcut(.delete, modifiers: [])
                .disabled(!canDeleteSelectedSegment)
            Button("", action: viewModel.undo)
                .keyboardShortcut("z", modifiers: [.command])
                .disabled(!viewModel.canUndo)
            Button("", action: viewModel.redo)
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!viewModel.canRedo)
        }
        .frame(width: 0, height: 0)
        .opacity(0)
    }
}

/// Small downward-pointing triangle for the playhead's top handle.
private struct PlayheadTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
