import EditModel
import SwiftUI

/// Transport row, docked directly above `TimelineView`: playback transport (back-to-
/// start / play-pause / forward-to-end — Space shortcut on play/pause, carried over
/// unchanged), a playback-speed menu (`PlayerController.playbackRate`), the current/
/// total elapsed time, «Разделить»/«Удалить» (moved out of `TimelineView`'s old inline
/// toolbar), and the timeline zoom slider (1×–4×, drives `TimelineView.timelineScale`).
/// Replaces the old floating pill (formerly overlaid on the preview) — this now spans
/// the editor's full width as a plain docked row.
struct TransportBar: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var player: PlayerController
    @Binding var selectedSegmentID: String?
    @Binding var selectedReplaceRange: TimeRange?
    let canReplaceSelection: Bool
    let onReplaceSelection: () -> Void
    @Binding var selectedTrack: EditorTrackSelection
    var onReplaceVideo: () -> Void
    var onRecordVoice: () -> Void
    @Binding var timelineScale: CGFloat

    private static let speeds: [Float] = [1.0, 1.25, 1.5, 2.0]
    private enum Panel { case track, playbackSpeed, segment }
    @State private var activePanel: Panel?

    private func presented(_ panel: Panel) -> Binding<Bool> {
        Binding(get: { activePanel == panel }, set: { if !$0, activePanel == panel { activePanel = nil } })
    }

    private func perform(_ action: @escaping () -> Void) {
        activePanel = nil
        DispatchQueue.main.async(execute: action)
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                HStack(spacing: 10) {
                    transportControls
                    if proxy.size.width > 350 { speedMenu }
                    timeReadout
                    Spacer(minLength: 0)
                    if proxy.size.width > 620 { zoomSlider }
                }
                .padding(.horizontal, 12).frame(maxHeight: .infinity)
            }.frame(height: 44)
            Divider()
            HStack(spacing: 8) {
                trackSelector
                ViewThatFits(in: .horizontal) {
                    splitDeleteControls(compact: false)
                    splitDeleteControls(compact: true)
                }
                .popover(isPresented: presented(.segment), arrowEdge: .top) { segmentPanel }
                Spacer(minLength: 0)
                if selectedReplaceRange != nil {
                    Button { selectedReplaceRange = nil } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.plain).help(QreataL10n.tr("transport.clearSelection"))
                }
            }
            .padding(.horizontal, 12).frame(height: 44)
        }
        .onChange(of: selectedSegmentID) { _, _ in activePanel = nil }
        .onChange(of: selectedReplaceRange) { _, _ in activePanel = nil }
        .background(Theme.Light.surface)
        .overlay(alignment: .top) { Rectangle().fill(Theme.Light.line).frame(height: 1) }
    }

    // MARK: - Transport

    private var transportControls: some View {
        HStack(spacing: 10) {
            Button {
                player.seek(toEdited: 0)
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.system(size: 12))
                    .frame(width: 14, height: 14)
            }
            .buttonStyle(.qreataCircularSecondary)
            .help(QreataL10n.tr("transport.toStart"))
            .accessibilityLabel(QreataL10n.tr("transport.toStart"))

            Button {
                if player.isPlaying {
                    player.pause()
                } else {
                    player.play()
                }
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 14))
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.qreataCircularAccent)
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityLabel(player.isPlaying ? QreataL10n.tr("editor.pause") : QreataL10n.tr("editor.play"))
            .help(player.isPlaying ? QreataL10n.tr("editor.pause") : QreataL10n.tr("editor.play"))

            Button {
                player.seek(toEdited: viewModel.editedDuration)
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: 12))
                    .frame(width: 14, height: 14)
            }
            .buttonStyle(.qreataCircularSecondary)
            .help(QreataL10n.tr("transport.toEnd"))
            .accessibilityLabel(QreataL10n.tr("transport.toEnd"))
        }
    }

    // MARK: - Speed menu

    private var trackSelector: some View {
        Button { activePanel = .track } label: {
            HStack(spacing: 6) {
                Image(systemName: trackIcon(selectedTrack))
                Text(QreataL10n.tr("transport.track." + selectedTrack.rawValue))
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
        }
        .buttonStyle(.qreataCompact).fixedSize()
        .accessibilityLabel(QreataL10n.tr("transport.track"))
        .accessibilityValue(QreataL10n.tr("transport.track." + selectedTrack.rawValue))
        .popover(isPresented: presented(.track), arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 4) {
                panelTitle("transport.track")
                ForEach(EditorTrackSelection.allCases, id: \.self) { track in
                    panelAction("transport.track." + track.rawValue, icon: trackIcon(track), selected: selectedTrack == track) {
                        selectedTrack = track
                    }
                }
            }.padding(10).frame(width: 210).background(Theme.Light.surface)
        }
    }

    private func trackIcon(_ track: EditorTrackSelection) -> String {
        switch track {
        case .all: "square.stack.3d.up"
        case .screen: "rectangle.on.rectangle"
        case .microphone: "waveform"
        }
    }

    private var speedMenu: some View {
        Button { activePanel = .playbackSpeed } label: {
            HStack(spacing: 5) {
                Text(Self.speedLabel(player.playbackRate))
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
        }
        .buttonStyle(.qreataCompact).fixedSize()
        .help(QreataL10n.tr("transport.speed"))
        .accessibilityLabel(QreataL10n.tr("transport.speed"))
        .popover(isPresented: presented(.playbackSpeed), arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 12) {
                panelTitle("transport.speed")
                HStack(spacing: 6) {
                    ForEach(Self.speeds, id: \.self) { speed in
                        speedChip(Double(speed), selected: player.playbackRate == speed) {
                            player.playbackRate = speed
                        }
                    }
                }
            }.padding(14).background(Theme.Light.surface)
        }
    }

    private func panelTitle(_ key: String) -> some View {
        Text(QreataL10n.tr(key))
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Theme.Light.textSecondary)
            .padding(.horizontal, 8).padding(.vertical, 6)
    }

    private func panelAction(_ key: String, icon: String, selected: Bool = false,
                             action: @escaping () -> Void) -> some View {
        Button { perform(action) } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 18).foregroundStyle(Theme.accent)
                Text(QreataL10n.tr(key)).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if selected { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }.buttonStyle(EditorPanelRowStyle(selected: selected))
    }

    private func speedChip(_ speed: Double, selected: Bool, action: @escaping () -> Void) -> some View {
        Button { perform(action) } label: {
            Text(Self.speedLabel(Float(speed)))
                .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                .frame(minWidth: 30).padding(.horizontal, 6).padding(.vertical, 8)
        }.buttonStyle(EditorPanelRowStyle(selected: selected))
    }

    private var segmentPanel: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                panelTitle("transport.fragmentActions")
                Spacer()
                if let range = sourceRange {
                    Text("\(formatTime(Timeline.editedTime(forSource: range.start, in: viewModel.state.segments)))–\(formatTime(Timeline.editedTime(forSource: range.end, in: viewModel.state.segments)))")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.Light.textSecondary).padding(.trailing, 8)
                }
            }
            panelAction("transport.replaceVideo", icon: "video.badge.plus", action: onReplaceVideo)
            panelAction("transport.recordVoice", icon: "mic", action: onRecordVoice)
            panelAction("transport.removeVoice", icon: "waveform.slash", action: deleteVoice)
            panelAction("transport.freezeVideo", icon: "pause.rectangle") {
                guard let range = sourceRange else { return }
                player.pause(); viewModel.freezeScreen(range: range)
            }
            if let segment = selectedSegment {
                if (viewModel.state.screenFreezeRanges ?? []).contains(where: { $0.start <= segment.start && $0.end >= segment.end }) {
                    panelAction("transport.restoreVideo", icon: "arrow.uturn.backward") {
                        viewModel.toggleScreenFreeze(segmentID: segment.id)
                    }
                }
                Divider().padding(.vertical, 6)
                panelAction(segment.muted ? "transport.unmuteSegment" : "transport.muteSegment", icon: segment.muted ? "speaker.wave.2" : "speaker.slash") {
                    viewModel.setSegmentMuted(id: segment.id, muted: !segment.muted)
                }
                panelTitle("transport.segmentSpeed")
                HStack(spacing: 4) {
                    ForEach([1.0, 1.25, 1.5, 2.0, 3.0, 4.0], id: \.self) { speed in
                        speedChip(speed, selected: segment.speed == speed) {
                            viewModel.setSegmentSpeed(id: segment.id, speed: speed)
                        }
                    }
                }.padding(.horizontal, 6).padding(.bottom, 5)
            }
            Divider().padding(.vertical, 6)
            panelAction("transport.replaceTake", icon: "arrow.triangle.2.circlepath", action: onReplaceSelection)
        }
        .padding(10).frame(width: 336).background(Theme.Light.surface)
    }

    /// Explicit strings, not `String(format:)` — `"%.2g"` on `1.25` renders `"1.2x"`
    /// (2 significant digits truncates the trailing `5`), silently mislabeling the speed.
    /// `Self.speeds` is a small fixed set, so an explicit table is simpler and exact.
    private static func speedLabel(_ speed: Float) -> String {
        switch speed {
        case 1.0: return "1x"
        case 1.25: return "1.25x"
        case 1.5: return "1.5x"
        case 2.0: return "2x"
        default: return speed == speed.rounded() ? "\(Int(speed))x" : String(format: "%.3gx", speed)
        }
    }

    private var timeReadout: some View {
        Text("\(formatTime(viewModel.playheadEdited)) / \(formatTime(viewModel.editedDuration))")
            .font(.system(size: 12, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(.secondary)
    }

    // MARK: - Split / delete (moved from `TimelineView`'s old toolbar)

    private func splitDeleteControls(compact: Bool) -> some View {
        HStack(spacing: 8) {
            Button(action: viewModel.splitAtPlayhead) {
                if compact { Image(systemName: "scissors") }
                else { Text(QreataL10n.tr("transport.split")) }
            }.buttonStyle(.qreataCompact).fixedSize()
                .help(QreataL10n.tr("transport.split"))
            Button(action: deleteSelectedSegment) {
                if compact { Image(systemName: "trash") }
                else { Text(QreataL10n.tr("transport.delete")) }
            }.buttonStyle(.qreataCompact).disabled(sourceRange == nil).fixedSize()
                .help(QreataL10n.tr("transport.deleteHint." + selectedTrack.rawValue))
            Button { activePanel = .segment } label: {
                if compact { Image(systemName: "ellipsis.circle") }
                else {
                    HStack(spacing: 6) {
                        Label(QreataL10n.tr("transport.fragmentActions"), systemImage: "ellipsis.circle")
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    }
                }
            }
            .buttonStyle(.qreataCompact).fixedSize().disabled(!canReplaceSelection)
            .help(QreataL10n.tr("transport.fragmentActions"))
        }
    }

    private var sourceRange: TimeRange? {
        if let selectedReplaceRange {
            return ReplaceTakeSelectionResolver.resolve(editedRange: selectedReplaceRange,
                segments: viewModel.state.segments, minimumDuration: 0)?.sourceRange
        }
        return selectedSegment.map { TimeRange(start: $0.start, end: $0.end) }
    }

    private func deleteVoice() {
        guard let range = sourceRange else { return }
        player.pause()
        viewModel.addTrackMediaEdit(TrackMediaEdit(role: .microphone, range: range))
    }

    private var selectedSegment: EditSegment? {
        viewModel.state.segments.first { $0.id == selectedSegmentID }
    }

    private func deleteSelectedSegment() {
        player.pause()
        if viewModel.deleteTimelineSelection(track: selectedTrack, segmentID: selectedSegmentID,
                                              editedRange: selectedReplaceRange), selectedTrack != .microphone {
            selectedSegmentID = nil
            selectedReplaceRange = nil
        }
    }


    // MARK: - Timeline zoom

    private var zoomSlider: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Text(QreataL10n.tr("effects.zoom"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.Light.textSecondary)
            QreataSlider(value: Binding(
                get: { Double(timelineScale) },
                set: { timelineScale = CGFloat($0) }
            ), in: 1...4, step: 0.5)
                .frame(width: 84)
                .accessibilityLabel(QreataL10n.tr("effects.zoom"))
            Text(String(format: "%.1f×", timelineScale))
                .font(.system(size: 11, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(Theme.Light.textSecondary)
                .frame(width: 38, alignment: .trailing)
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        let clamped = max(0, seconds.isFinite ? seconds : 0)
        let total = Int(clamped.rounded(.down))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

/// Plain SwiftUI controls keep editor menus independent of NSMenu's selection colors.
private struct EditorPanelRowStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration, selected: selected)
    }

    private struct Row: View {
        let configuration: ButtonStyle.Configuration
        let selected: Bool
        @State private var hovering = false

        var body: some View {
            configuration.label
                .foregroundStyle(selected ? Theme.accent : Theme.Light.textPrimary)
                .background(Theme.accent.opacity(configuration.isPressed ? 0.18 : (hovering || selected ? 0.09 : 0)))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
                .pointingCursor()
        }
    }
}
