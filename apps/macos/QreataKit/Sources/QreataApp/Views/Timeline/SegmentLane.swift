import AppKit
import AVFoundation
import EditModel
import SwiftUI

/// Segment track: rounded blocks for each edit segment plus the two outer trim handles.
/// Split out of `TimelineView` — bindings/actions moved verbatim, only the trim-handle
/// width and lane height changed to match the new visual spec (8pt handles / 56pt lane).
/// `selectedSegmentID` stays a binding owned by `TimelineView` since its toolbar (delete
/// button) and keyboard shortcut also read/act on it.
struct SegmentLane: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var player: PlayerController
    let geometry: TimelineGeometry
    @Binding var selectedSegmentID: String?
    @Binding var selectedTrack: EditorTrackSelection
    @Binding var selectedReplaceRange: TimeRange?

    @State private var isHoveringLeadingTrimHandle = false
    @State private var isHoveringTrailingTrimHandle = false

    /// Owned here (not passed in) so it persists across `SegmentLane`'s own re-renders —
    /// `@StateObject`, not `@State`/`let`, since a plain stored property would be
    /// recreated (losing every cached thumbnail) every time this value-type view rebuilds.
    /// Shared across every segment's filmstrip strip in this track.
    @StateObject private var filmstripCache = FilmstripCacheLive()

    static let trackHeight: CGFloat = 56
    /// Trim handle hit-zone width — 8pt per the direct-manipulation spec (zoom badges use
    /// a separate, slightly wider `ZoomLane.zoomEdgeHitWidth`).
    private static let handleWidth: CGFloat = 8
    /// Visual inset applied to each drawn segment rect so adjoining blocks read as
    /// separated by a ~2pt gap, without touching `TimelineGeometry`'s pixel math.
    private static let segmentGapInset: CGFloat = 1
    /// Filmstrip thumbnail aspect ratio (16:9, matching a typical screen recording) —
    /// thumb width is derived from the track height so thumbnails never look stretched.
    private static let filmstripAspect: CGFloat = 16.0 / 9.0

    /// Segments as rounded blocks: a filmstrip of screen-recording thumbnails fills each
    /// block (clipped to its rounded rect), with a subtle flat accent tint on top so
    /// selection state (brighter tint + white border) still reads clearly over the
    /// frames. A 1pt inset on each rect (drawn, not geometric) reads as a ~2pt gap between
    /// adjoining blocks.
    var body: some View {
        let segments = viewModel.state.segments
        let rects = geometry.segmentRects(segments: segments, height: Self.trackHeight)
        let strips = FilmstripPlan.thumbnails(segments: segments, geometry: geometry,
                                              trackHeight: Self.trackHeight, thumbWidth: filmstripThumbWidth,
                                              leadIn: player.screenLeadIn)
        let stripsByID = Dictionary(uniqueKeysWithValues: strips.map { ($0.segmentID, $0) })
        let asset = player.screenPlayer.currentItem?.asset

        return ZStack(alignment: .topLeading) {
            ForEach(rects, id: \.id) { item in
                let isSelected = selectedSegmentID == item.id && selectedTrack != .microphone
                let segment = segments.first { $0.id == item.id }
                let frozen = segment.map { segment in
                    (viewModel.state.screenFreezeRanges ?? []).contains { $0.start < segment.end && $0.end > segment.start }
                } ?? false
                let clippedWidth = max(item.rect.width - Self.segmentGapInset * 2, 1)
                ZStack(alignment: .topLeading) {
                    if let asset, let strip = stripsByID[item.id] {
                        filmstrip(strip: strip, asset: asset, height: item.rect.height)
                    } else {
                        Theme.Light.line
                    }
                    if let segment, segment.muted || segment.speed != 1 || frozen {
                        HStack(spacing: 3) {
                            if frozen { Label(QreataL10n.tr("transport.freezeVideo"), systemImage: "pause.rectangle") }
                            if segment.muted { Image(systemName: "speaker.slash.fill") }
                            if segment.speed != 1 { Text("\(String(format: "%g", segment.speed))×") }
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 3)
                        .background(Theme.Light.textPrimary.opacity(0.8))
                        .clipShape(Capsule())
                        .padding(4)
                    }
                }
                .frame(width: clippedWidth, height: item.rect.height)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.segment, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.segment, style: .continuous)
                        .stroke(isSelected ? Theme.accent : Theme.Light.line,
                                lineWidth: isSelected ? 2 : 1)
                )
                .shadow(color: isSelected ? Theme.accent.opacity(0.22) : .clear, radius: 3)
                .position(x: item.rect.midX, y: item.rect.midY)
                .onTapGesture { selectedSegmentID = item.id; selectedTrack = .screen; selectedReplaceRange = nil }
            }
            if let first = rects.first {
                trimHandle(edge: .leading, x: first.rect.minX, height: first.rect.height,
                          geometry: geometry, isSegmentSelected: selectedSegmentID == first.id)
            }
            if let last = rects.last {
                trimHandle(edge: .trailing, x: last.rect.maxX, height: last.rect.height,
                          geometry: geometry, isSegmentSelected: selectedSegmentID == last.id)
            }
            cutMarkers(geometry: geometry)
        }
        .frame(height: Self.trackHeight)
    }

    /// Small "−N,Nс" pills at every cut point (gaps between segments, plus leading/
    /// trailing trims) — purely informational, no gesture of its own, drawn above the
    /// segment blocks so they stay legible over the filmstrip. `CutMarkerPlan` is pure/
    /// tested; this just positions its output using the same `geometry` the segment rects
    /// use, so a marker always sits exactly on the boundary it describes.
    private func cutMarkers(geometry: TimelineGeometry) -> some View {
        let markers = CutMarkerPlan.markers(segments: viewModel.state.segments,
                                            sourceDuration: viewModel.manifest.durationSeconds)
        return ForEach(Array(markers.enumerated()), id: \.offset) { _, marker in
            let x = geometry.x(forEdited: marker.editedTime)
            Text(CutMarkerPlan.label(removedSeconds: marker.removedSeconds))
                .font(.system(size: 8, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(Theme.Light.textPrimary.opacity(0.75))
                .clipShape(Capsule())
                .position(x: x, y: 6)
                .allowsHitTesting(false)
        }
    }

    /// Thumbnail width derived from the track height so frames render at their native-ish
    /// aspect ratio rather than looking squashed/stretched.
    private var filmstripThumbWidth: CGFloat {
        Self.trackHeight * Self.filmstripAspect
    }

    /// One segment's filmstrip: its thumbnail slots laid out left-to-right with a hairline
    /// 1px separator between adjacent frames — no gradients of its own (the selection tint
    /// above supplies that), just the plain frames.
    private func filmstrip(strip: FilmstripPlan.SegmentStrip, asset: AVAsset, height: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(strip.thumbnails.enumerated()), id: \.offset) { _, thumb in
                FilmstripThumbnailView(asset: asset, plan: thumb,
                                      size: CGSize(width: thumb.width, height: height),
                                      composition: player.screenPlayer.currentItem?.videoComposition,
                                      cache: filmstripCache)
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(Theme.Light.line).frame(width: 1)
                    }
            }
        }
        .frame(height: height, alignment: .leading)
    }

    /// Draggable handle at the outer edge of the very first/last segment. Only the
    /// overall clip start/end are trimmable this way — trimming an interior segment
    /// boundary would require also moving its neighbor, which is out of scope here.
    ///
    /// The hit zone (`Self.handleWidth`, 8pt — kept wide enough to grab comfortably) is
    /// always active; the visible grip — two short vertical lines, like a standard resize
    /// grabber — only renders while hovering or while the handle's own segment is
    /// selected, so the timeline doesn't default to two permanent solid white bars at
    /// every edge. A cursor rectangle provides direct feedback that the edge is
    /// draggable without relying on a globally balanced hover push/pop stack.
    private func trimHandle(edge: HorizontalEdge, x: CGFloat, height: CGFloat,
                            geometry: TimelineGeometry, isSegmentSelected: Bool) -> some View {
        let isHovering = edge == .leading ? isHoveringLeadingTrimHandle : isHoveringTrailingTrimHandle
        let showGrip = isHovering || isSegmentSelected

        return ZStack {
            Color.clear
            if showGrip {
                HStack(spacing: 2) {
                    Rectangle().fill(Theme.accent).frame(width: 1.5)
                    Rectangle().fill(Theme.accent).frame(width: 1.5)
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
        }
        .horizontalResizeCursor()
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
