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

    private static let badgeHeight: CGFloat = 18
    private static let trackHeight: CGFloat = 44
    private static let rowSpacing: CGFloat = 4
    private static let handleWidth: CGFloat = 8
    private static let trackCoordinateSpace = "qreata.timelineTrack"

    public init(viewModel: EditorViewModel, player: PlayerController) {
        self.viewModel = viewModel
        self.player = player
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            toolbar
            tracks
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(hiddenShortcuts)
    }

    // MARK: - Toolbar

    private var toolbar: some View {
        HStack(spacing: 8) {
            Button("Разделить", action: viewModel.splitAtPlayhead)

            Button("Удалить", action: deleteSelectedSegment)
                .disabled(!canDeleteSelectedSegment)

            Divider().frame(height: 16)

            Button {
                viewModel.undo()
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .disabled(!viewModel.canUndo)
            .help("Отменить")

            Button {
                viewModel.redo()
            } label: {
                Image(systemName: "arrow.uturn.forward")
            }
            .disabled(!viewModel.canRedo)
            .help("Повторить")

            Spacer()
        }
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

    private func zoomBadgeRow(geometry: TimelineGeometry) -> some View {
        let rects = geometry.zoomBadgeRects(regions: viewModel.state.zoomRegions,
                                            segments: viewModel.state.segments, height: Self.badgeHeight)
        return ZStack(alignment: .topLeading) {
            ForEach(rects, id: \.id) { item in
                RoundedRectangle(cornerRadius: 4)
                    .fill(viewModel.selectedZoomRegionID == item.id
                          ? Color.accentColor : Color.accentColor.opacity(0.5))
                    .frame(width: max(item.rect.width, 2), height: item.rect.height)
                    .position(x: item.rect.midX, y: item.rect.midY)
                    .onTapGesture { viewModel.selectedZoomRegionID = item.id }
            }
        }
        .frame(height: Self.badgeHeight)
    }

    private func segmentTrack(geometry: TimelineGeometry) -> some View {
        let rects = geometry.segmentRects(segments: viewModel.state.segments, height: Self.trackHeight)
        return ZStack(alignment: .topLeading) {
            ForEach(rects, id: \.id) { item in
                RoundedRectangle(cornerRadius: 6)
                    .fill(selectedSegmentID == item.id ? Color.accentColor : Color.gray.opacity(0.5))
                    .frame(width: max(item.rect.width, 1), height: item.rect.height)
                    .position(x: item.rect.midX, y: item.rect.midY)
                    .onTapGesture { selectedSegmentID = item.id }
            }
            if let first = rects.first {
                trimHandle(edge: .leading, x: first.rect.minX, height: first.rect.height, geometry: geometry)
            }
            if let last = rects.last {
                trimHandle(edge: .trailing, x: last.rect.maxX, height: last.rect.height, geometry: geometry)
            }
        }
        .frame(height: Self.trackHeight)
    }

    /// Draggable handle at the outer edge of the very first/last segment. Only the
    /// overall clip start/end are trimmable this way — trimming an interior segment
    /// boundary would require also moving its neighbor, which is out of scope here.
    private func trimHandle(edge: HorizontalEdge, x: CGFloat, height: CGFloat,
                            geometry: TimelineGeometry) -> some View {
        Rectangle()
            .fill(Color.white.opacity(0.9))
            .frame(width: Self.handleWidth, height: height)
            .position(x: x, y: height / 2)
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

    /// While playing, `PlayerController`'s periodic time observer overwrites
    /// `playheadEdited` from the pre-seek player position roughly every 33ms — racing
    /// with a drag's own seeks and making the playhead jitter/snap back. The standard
    /// scrubber fix: pause at the start of the drag (remembering whether playback was
    /// running), seek freely while dragging with no observer fighting back, and resume
    /// on release only if it was playing before.
    private func playheadLine(geometry: TimelineGeometry, totalHeight: CGFloat) -> some View {
        let x = geometry.x(forEdited: viewModel.playheadEdited)
        return Rectangle()
            .fill(Color.red)
            .frame(width: 2, height: totalHeight)
            .position(x: x, y: totalHeight / 2)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.trackCoordinateSpace))
                    .onChanged { value in
                        if !isScrubbingPlayhead {
                            isScrubbingPlayhead = true
                            wasPlayingBeforeScrub = player.isPlaying
                            if player.isPlaying { player.pause() }
                        }
                        player.seek(toEdited: geometry.editedTime(forX: value.location.x))
                    }
                    .onEnded { _ in
                        isScrubbingPlayhead = false
                        if wasPlayingBeforeScrub { player.play() }
                    }
            )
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
