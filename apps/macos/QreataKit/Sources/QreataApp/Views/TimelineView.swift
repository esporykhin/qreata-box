import AppKit
import EditModel
import SwiftUI
import Transcription

/// Segment/zoom-region timeline: a time ruler, a zoom-badge row (`ZoomLane`) above a
/// segment track (`SegmentLane`), and a draggable playhead spanning both, all wrapped in
/// a horizontal `ScrollView` so `timelineScale` (1–4, driven by the transport row's zoom
/// slider) can widen the tracks past the visible viewport. All pixel math is delegated
/// to `TimelineGeometry`; this view wires the ruler/playhead/toast and hosts the two lane
/// subviews. The old inline toolbar (split/delete/undo/redo) is gone — undo/redo moved to
/// `MainTopBar`, split/delete moved to the transport row (`TransportBar`) — but the
/// keyboard shortcuts for all four stay wired here via `hiddenShortcuts`.
public struct TimelineView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var player: PlayerController
    /// Drives the transcript panel; also the source for `WordTokenLane` — that lane only
    /// mounts once `transcription.phase` is `.done`, so v1's per-segment word chips never
    /// show up while transcription is still running.
    @ObservedObject var transcription: TranscriptionViewModel

    /// Owned by `EditorWindowView` (not here) so the same decoded-samples cache is shared
    /// with the «Обрезка» cut panel's silence detection — both read the identical
    /// `MicSampleReaderLive` instance instead of decoding `mic.m4a` twice. Passed in as
    /// `@ObservedObject` (not `@StateObject`) accordingly; this mirrors `SegmentLane`'s
    /// own `filmstripCache` pattern except for the ownership move.
    @ObservedObject var micSampleReader: MicSampleReaderLive

    /// Selected segment — owned by `EditorWindowView` (not local `@State`) since the
    /// transport row's «Удалить» button, a sibling view, also reads/acts on it.
    @Binding var selectedSegmentID: String?
    /// Shift-dragged Replace Take interval in edited timeline time.
    @Binding var selectedReplaceRange: TimeRange?
    @Binding var selectedTrack: EditorTrackSelection
    /// Timeline zoom factor (1–4), owned by `EditorWindowView` and driven by the
    /// transport row's zoom slider — multiplies `TimelineGeometry`'s width so tracks can
    /// scroll past the visible viewport instead of always fitting it exactly.
    @Binding var timelineScale: CGFloat

    /// Rejection toast state, driven by `viewModel.rejectionSeq` — see `showRejectionToast`.
    @State private var toastMessage: String?
    @State private var toastHideTask: Task<Void, Never>?

    /// Scrub state for the ruler row's own drag-to-seek gesture (see `rulerScrubGesture`)
    /// — mirrors `ZoomLane`'s `wasPlayingBeforeScrub`/`isScrubbingPlayhead`, but the ruler
    /// has no zoom-region-creation mode to switch into, so it doesn't need the
    /// `isCreatingZoomDrag` half of that state machine.
    @State private var wasPlayingBeforeRulerScrub = false
    @State private var isScrubbingRuler = false
    @State private var isSelectingReplaceRange = false
    @State private var replaceRangeAnchor: Double?
    @State private var showMicrophoneLane = true
    @State private var showWordsLane = true
    @State private var showZoomLane = true

    private static let rulerHeight: CGFloat = 16
    private static let rowSpacing: CGFloat = 8
    private static let gutterWidth: CGFloat = 124
    private static let toastAutoHide: Duration = .seconds(2)

    /// Named coordinate space shared by `SegmentLane` and `ZoomLane`'s drag gestures —
    /// established once here, on the parent `ZStack`, so pixel positions reported by
    /// both lanes' gestures (and the playhead) agree on the same origin.
    static let trackCoordinateSpace = "qreata.timelineTrack"

    public init(viewModel: EditorViewModel, player: PlayerController, transcription: TranscriptionViewModel,
                micSampleReader: MicSampleReaderLive,
                selectedSegmentID: Binding<String?>,
                selectedReplaceRange: Binding<TimeRange?> = .constant(nil),
                selectedTrack: Binding<EditorTrackSelection> = .constant(.all),
                timelineScale: Binding<CGFloat>) {
        self.viewModel = viewModel
        self.player = player
        self.transcription = transcription
        self.micSampleReader = micSampleReader
        _selectedSegmentID = selectedSegmentID
        _selectedReplaceRange = selectedReplaceRange
        _selectedTrack = selectedTrack
        _timelineScale = timelineScale
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            tracks
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, 12)
        .frame(minHeight: 110)
        .background(hiddenShortcuts)
        .background(Theme.Light.sidebar)
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.Light.line).frame(height: 1)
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
                    .background(Capsule(style: .continuous).fill(Theme.Light.textPrimary))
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

    // MARK: - Selection helpers (used by `hiddenShortcuts`; the visible split/delete
    // buttons now live in the transport row, `TransportBar`)

    private var selectedSourceRange: TimeRange? {
        if let selectedReplaceRange {
            return ReplaceTakeSelectionResolver.resolve(editedRange: selectedReplaceRange,
                segments: viewModel.state.segments, minimumDuration: 0)?.sourceRange
        }
        return viewModel.state.segments.first { $0.id == selectedSegmentID }
            .map { TimeRange(start: $0.start, end: $0.end) }
    }

    private var canDeleteSelectedSegment: Bool { selectedSourceRange != nil }

    private func deleteSelectedSegment() {
        player.pause()
        if viewModel.deleteTimelineSelection(track: selectedTrack, segmentID: selectedSegmentID,
                                              editedRange: selectedReplaceRange), selectedTrack != .microphone {
            selectedSegmentID = nil
            selectedReplaceRange = nil
        }
    }


    // MARK: - Tracks (ruler + waveform lane + segment lane + word-token lane + zoom lane + playhead)

    /// Whether `WaveformLane` should be mounted at all — only when the project actually
    /// has a mic track (no track, nothing to show a waveform for).
    private var hasMicTrack: Bool {
        viewModel.microphonePlaybackURL != nil || viewModel.manifest.micFile != nil || viewModel.manifest.hasChunkTimeline(for: .microphone)
    }

    /// Whether `WordTokenLane` should be mounted — only once transcription has actually
    /// produced a `Transcript` to lay chips out from.
    private var doneTranscript: Transcript? {
        if case .done(let transcript) = transcription.phase {
            return Transcript(locale: transcript.locale,
                              segments: TranscriptMapper.visibleSourceSegments(
                                transcript, segments: viewModel.state.segments),
                              createdAt: transcript.createdAt,
                              timebase: transcript.timebase)
        }
        return nil
    }

    private var micURL: URL? {
        viewModel.microphonePlaybackURL
    }

    /// Total content height for one row of tracks — fixed regardless of `timelineScale`
    /// (only width scales), but varies with whether the optional waveform/word-token lanes
    /// are mounted (mic track present / transcript done) so the ScrollView's frame always
    /// matches what `trackContent` actually lays out.
    private var totalTracksHeight: CGFloat {
        var height = Self.rulerHeight
        if hasMicTrack { height += Self.rowSpacing + WaveformLane.height }
        height += Self.rowSpacing + SegmentLane.trackHeight
        if doneTranscript != nil { height += Self.rowSpacing + WordTokenLane.height }
        height += Self.rowSpacing + ZoomLane.badgeHeight
        if showPrivacyLane { height += Self.rowSpacing + PrivacyLane.height(count: viewModel.state.privacyRegions?.count ?? 0) }
        return height
    }

    /// `outer` (an enclosing `GeometryReader`, unaffected by the `ScrollView` inside it)
    /// captures the viewport's un-scaled available width; `timelineScale` (1–4, from the
    /// transport row's zoom slider) multiplies it to produce the actual scrollable
    /// content width passed into `TimelineGeometry`. At `timelineScale == 1` the content
    /// exactly fills the viewport and nothing scrolls — identical to the pre-ScrollView
    /// behavior.
    private var tracks: some View {
        GeometryReader { outer in
            HStack(alignment: .top, spacing: Theme.Spacing.row) {
                trackGutter.frame(width: Self.gutterWidth)
                ScrollView(.horizontal, showsIndicators: true) {
                    let viewportWidth = max(1, outer.size.width - Self.gutterWidth - Theme.Spacing.row)
                    trackContent(width: max(viewportWidth * timelineScale, viewportWidth))
                }
            }
        }
        .frame(height: totalTracksHeight)
    }

    private var trackGutter: some View {
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            Color.clear.frame(height: Self.rulerHeight)
            if hasMicTrack {
                timelineTrackLabel(QreataL10n.tr("timeline.microphone"), icon: viewModel.effectiveAudioMix.microphoneMuted
                                   ? "speaker.slash.fill" : "speaker.wave.2.fill") {
                    var mix = viewModel.effectiveAudioMix
                    mix.microphoneMuted.toggle()
                    viewModel.setAudioMix(mix)
                }
                .frame(height: WaveformLane.height)
            }
            timelineTrackLabel(QreataL10n.tr("timeline.video")).frame(height: SegmentLane.trackHeight)
            if doneTranscript != nil {
                timelineTrackLabel(QreataL10n.tr("timeline.speech"), icon: showWordsLane ? "eye.fill" : "eye.slash") {
                    showWordsLane.toggle()
                }
                    .frame(height: WordTokenLane.height)
            }
            timelineTrackLabel(QreataL10n.tr("timeline.zoom"), icon: showZoomLane ? "eye.fill" : "eye.slash") {
                showZoomLane.toggle()
            }
            .frame(height: ZoomLane.badgeHeight)
            if showPrivacyLane {
                timelineTrackLabel(QreataL10n.tr("privacy.title"), icon: "pencil") {
                    player.pause(); viewModel.showPrivacyEditor = true
                }.frame(height: PrivacyLane.height(count: viewModel.state.privacyRegions?.count ?? 0))
            }
        }
    }

    private func timelineTrackLabel(_ title: String, icon: String? = nil,
                                    action: (() -> Void)? = nil) -> some View {
        HStack(spacing: Theme.Spacing.xs) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.6)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .foregroundStyle(Theme.Light.textSecondary)
            Spacer(minLength: 0)
            if let icon, let action {
                Button(action: action) {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.Light.textSecondary)
                }
                .buttonStyle(.plain)
                .fixedSize()
                .pointingCursor()
                .help(title)
            }
        }
    }

    /// The actual ruler/waveform-lane/segment-lane/word-token-lane/zoom-lane/playhead
    /// stack, at a fixed pixel `width` (the scrollable content). `Self.trackCoordinateSpace`
    /// is established here, inside the `ScrollView`'s content — every lane's drag/tap
    /// gestures report positions relative to this view regardless of the current scroll
    /// offset, so trim/scrub/tap gestures keep working unchanged after the `ScrollView`
    /// wrap. Lane order (ruler → waveform → segments → word tokens → zoom) is the visual
    /// spec's stack order; `ZoomLane` moving to the bottom (it used to sit right under the
    /// ruler) doesn't affect any gesture since every lane shares the same coordinate space
    /// regardless of its vertical position.
    private func trackContent(width: CGFloat) -> some View {
        let geometry = TimelineGeometry(editedDuration: viewModel.editedDuration, width: width)
        let totalHeight = totalTracksHeight
        return ZStack(alignment: .topLeading) {
            replaceSelectionOverlay(geometry: geometry, height: totalHeight)
            VStack(alignment: .leading, spacing: Self.rowSpacing) {
                ruler(geometry: geometry)
                if hasMicTrack, let micURL {
                    if showMicrophoneLane {
                        WaveformLane(viewModel: viewModel, player: player, geometry: geometry,
                                    micURL: micURL, sampleReader: micSampleReader)
                            .contentShape(Rectangle())
                            .gesture(audioSelectionGesture(geometry: geometry))
                            .overlay(alignment: .leading) {
                                if selectedTrack == .microphone, let source = selectedSourceRange {
                                    let start = Timeline.editedTime(forSource: source.start, in: viewModel.state.segments)
                                    let end = Timeline.editedTime(forSource: source.end, in: viewModel.state.segments)
                                    RoundedRectangle(cornerRadius: 4).fill(Theme.accent.opacity(0.12))
                                        .overlay { RoundedRectangle(cornerRadius: 4).stroke(Theme.accent, lineWidth: 1) }
                                        .frame(width: max(1, geometry.x(forEdited: end) - geometry.x(forEdited: start)))
                                        .offset(x: geometry.x(forEdited: start)).allowsHitTesting(false)
                                }
                            }
                    } else {
                        Color.clear.frame(height: WaveformLane.height)
                    }
                }
                SegmentLane(viewModel: viewModel, player: player, geometry: geometry, selectedSegmentID: $selectedSegmentID, selectedTrack: $selectedTrack, selectedReplaceRange: $selectedReplaceRange)
                if let transcript = doneTranscript {
                    if showWordsLane {
                        WordTokenLane(viewModel: viewModel, player: player, geometry: geometry, transcript: transcript)
                    } else {
                        Color.clear.frame(height: WordTokenLane.height)
                    }
                }
                if showZoomLane {
                    ZoomLane(viewModel: viewModel, player: player, geometry: geometry)
                } else {
                    Color.clear.frame(height: ZoomLane.badgeHeight)
                }
                if showPrivacyLane {
                    PrivacyLane(viewModel: viewModel, player: player, geometry: geometry)
                }
            }
            playheadLine(geometry: geometry, totalHeight: totalHeight)
        }
        .frame(width: width, height: totalHeight, alignment: .topLeading)
        .coordinateSpace(name: Self.trackCoordinateSpace)
    }

    private var showPrivacyLane: Bool {
        viewModel.showPrivacyEditor || !(viewModel.state.privacyRegions ?? []).isEmpty
    }

    @ViewBuilder
    private func replaceSelectionOverlay(geometry: TimelineGeometry, height: CGFloat) -> some View {
        if let range = selectedReplaceRange {
            let startX = geometry.x(forEdited: range.start)
            let endX = geometry.x(forEdited: range.end)
            Rectangle()
                .fill(Theme.accent.opacity(0.16))
                .overlay(Rectangle().stroke(Theme.accent.opacity(0.8), lineWidth: 1))
                .frame(width: max(endX - startX, 1), height: height)
                .position(x: (startX + endX) / 2, y: height / 2)
                .allowsHitTesting(false)
        }
    }

    // MARK: - Ruler

    /// Time ruler: a tick per second (taller every 5s) plus an `mm:ss` label every 5
    /// seconds, with a full-width drag-to-seek layer behind the ticks — this is where the
    /// playhead's own triangle handle (`playheadLine`) visually sits, so dragging "the
    /// playhead" and dragging anywhere else on the ruler are the same gesture. Ticks/labels
    /// themselves stay non-interactive; `rulerScrubGesture` on the background rect behind
    /// them owns tap/drag-to-seek for this row (mirrors `ZoomLane.rulerSeekLayer`, minus
    /// the drag-to-create-zoom-region mode switch, which only applies to the zoom row).
    private func ruler(geometry: TimelineGeometry) -> some View {
        let totalSeconds = max(Int(viewModel.editedDuration.rounded(.up)), 0)
        let labelSeconds = Self.rulerLabelSeconds(totalSeconds: totalSeconds, geometry: geometry)
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(Color.clear)
                .contentShape(Rectangle())
                .gesture(rulerScrubGesture(geometry: geometry))

            ForEach(0...totalSeconds, id: \.self) { second in
                let x = geometry.x(forEdited: Double(second))
                let isMajor = second % 5 == 0
                Rectangle()
                    .fill(Theme.Light.textMuted.opacity(0.45))
                    .frame(width: 1, height: isMajor ? 8 : 4)
                    .position(x: x, y: (isMajor ? 8 : 4) / 2)
                    .allowsHitTesting(false)
                // Only draw a label at the seconds `rulerLabelSeconds` picked — a plain
                // tick with no label at the other major (5s) ticks.
                if labelSeconds.contains(second) {
                    Text(rulerLabel(forSecond: second))
                        .font(.system(size: 9, weight: .medium))
                        .monospacedDigit()
                        .lineLimit(1)
                        .foregroundStyle(Theme.Light.disabled)
                        .fixedSize()
                        .position(x: x + 16, y: Self.rulerHeight - 4)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(height: Self.rulerHeight)
    }

    private func rulerLabel(forSecond second: Int) -> String {
        String(format: "%02d:%02d", second / 60, second % 60)
    }

    /// Estimated on-screen width of an "mm:ss" ruler label at the ruler's 9pt medium
    /// monospaced-digit font — used instead of an actual text-measurement pass (SwiftUI
    /// has no cheap synchronous string-width API here) so the thinning pass below stays a
    /// simple arithmetic walk over candidate seconds.
    private static let rulerEstimatedLabelWidth: CGFloat = 44
    /// Minimum clear gap (in points) left between one drawn label's estimated right edge
    /// and the next candidate label's left edge — below this, adjacent "mm:ss" strings
    /// visually collide/overlap (the live-window bug this replaces).
    private static let rulerLabelGap: CGFloat = 8

    /// Runtime greedy thinning pass over the major (every-5s) tick positions: walks them
    /// left to right in actual on-screen x order (not a fixed modulo interval, which
    /// silently drifts out of sync with real pixel spacing whenever zoom or duration
    /// changes) and keeps a candidate only when it starts at least
    /// `rulerEstimatedLabelWidth + rulerLabelGap` past the last label actually drawn.
    /// Always keeps second 0 so the ruler never opens with a bare unlabeled first tick.
    private static func rulerLabelSeconds(totalSeconds: Int, geometry: TimelineGeometry) -> Set<Int> {
        guard totalSeconds > 0 else { return [0] }
        var drawn: Set<Int> = []
        var previousLabelEnd: CGFloat = -.infinity
        for second in stride(from: 0, through: totalSeconds, by: 5) {
            let x = geometry.x(forEdited: Double(second))
            guard x >= previousLabelEnd + rulerLabelGap else { continue }
            drawn.insert(second)
            previousLabelEnd = x + rulerEstimatedLabelWidth
        }
        return drawn
    }

    /// Drag-to-seek gesture for the ruler row — tolerant (`precise: false`) seeks while
    /// dragging, one exact (`precise: true`) seek on release, and pauses playback for the
    /// duration of the drag (resuming afterwards) exactly like `ZoomLane.rulerSeekLayer`'s
    /// scrub mode. `minimumDistance: 0` so a plain click (no drag) still seeks via the
    /// single `onChanged` call it produces.
    private func audioSelectionGesture(geometry: TimelineGeometry) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.trackCoordinateSpace))
            .onChanged { value in
                player.pause(); selectedTrack = .microphone
                let start = geometry.editedTime(forX: value.startLocation.x)
                let end = geometry.editedTime(forX: value.location.x)
                selectedReplaceRange = TimeRange(start: min(start, end), end: max(start, end))
            }
            .onEnded { value in
                let time = geometry.editedTime(forX: value.location.x)
                if let range = selectedReplaceRange, range.end - range.start < Timeline.minSegmentLength {
                    selectedReplaceRange = nil
                    selectedSegmentID = Timeline.segment(atEdited: time, in: viewModel.state.segments)?.id
                }
            }
    }

    private func rulerScrubGesture(geometry: TimelineGeometry) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.trackCoordinateSpace))
            .onChanged { value in
                if isSelectingReplaceRange || (!isScrubbingRuler && NSEvent.modifierFlags.contains(.shift)) {
                    if !isSelectingReplaceRange {
                        isSelectingReplaceRange = true
                        replaceRangeAnchor = geometry.editedTime(forX: value.startLocation.x)
                        wasPlayingBeforeRulerScrub = player.isPlaying
                        if player.isPlaying { player.pause() }
                    }
                    let anchor = replaceRangeAnchor ?? geometry.editedTime(forX: value.startLocation.x)
                    let current = geometry.editedTime(forX: value.location.x)
                    selectedReplaceRange = TimeRange(start: min(anchor, current), end: max(anchor, current))
                    return
                }
                if !isScrubbingRuler {
                    isScrubbingRuler = true
                    wasPlayingBeforeRulerScrub = player.isPlaying
                    if player.isPlaying { player.pause() }
                }
                player.seek(toEdited: geometry.editedTime(forX: value.location.x), precise: false)
            }
            .onEnded { value in
                if isSelectingReplaceRange {
                    let anchor = replaceRangeAnchor ?? geometry.editedTime(forX: value.startLocation.x)
                    let current = geometry.editedTime(forX: value.location.x)
                    let range = TimeRange(start: min(anchor, current), end: max(anchor, current))
                    selectedReplaceRange = range.end - range.start >= Timeline.minSegmentLength ? range : nil
                    isSelectingReplaceRange = false
                    replaceRangeAnchor = nil
                    if wasPlayingBeforeRulerScrub { player.play() }
                    return
                }
                player.seek(toEdited: geometry.editedTime(forX: value.location.x), precise: true)
                isScrubbingRuler = false
                if wasPlayingBeforeRulerScrub { player.play() }
            }
    }

    // MARK: - Playhead

    /// Purely decorative — the triangle handle + vertical line marking the current
    /// playhead position. `allowsHitTesting(false)` and no gesture of its own: it used to
    /// carry the drag-to-scrub gesture directly (spanning the full track height as a
    /// `ZStack` sibling on top of `SegmentLane`), which meant it could sit right on top
    /// of a segment's tap target — most visibly right after a split, where the playhead
    /// sits exactly on the new segment boundary — and swallow that segment's selection
    /// tap. Scrubbing now lives in this view's own `rulerScrubGesture` (the ruler row,
    /// where this handle visually sits) and in `ZoomLane.rulerSeekLayer` (see its doc
    /// comment) — neither overlaps `SegmentLane`, so segment taps can never be
    /// intercepted by playhead interaction again regardless of where the playhead is.
    private func playheadLine(geometry: TimelineGeometry, totalHeight: CGFloat) -> some View {
        let x = geometry.x(forEdited: viewModel.playheadEdited)
        return VStack(spacing: 0) {
            PlayheadTriangle()
                .fill(Theme.accent)
                .frame(width: 10, height: 6)
            Rectangle()
                .fill(Theme.Light.textPrimary)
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
