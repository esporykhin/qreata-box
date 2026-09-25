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
    @Binding var timelineScale: CGFloat

    private static let speeds: [Float] = [1.0, 1.25, 1.5, 2.0]
    /// Total row height, fixed regardless of parent layout — the row sits between two
    /// flexible siblings (the `ZStack` preview above, `maxHeight: .infinity`, and
    /// `TimelineView` below), so without an explicit height here a misbehaving ancestor
    /// could stretch it and blow up every icon inside along with it.
    private static let rowHeight: CGFloat = 44

    var body: some View {
        GeometryReader { proxy in
            if proxy.size.width < 760 {
                compactControls
            } else {
                fullControls
            }
        }
        .frame(height: Self.rowHeight)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.Light.surface)
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.Light.line).frame(height: 1)
        }
    }

    private var fullControls: some View {
        HStack(spacing: Theme.Spacing.sm) {
            transportControls
            speedMenu
            timeReadout
            Spacer(minLength: Theme.Spacing.sm)
            splitDeleteControls
            replaceControls
            Spacer(minLength: Theme.Spacing.sm)
            zoomSlider
        }
        .padding(.horizontal, Theme.Spacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var compactControls: some View {
        HStack(spacing: Theme.Spacing.sm) {
            transportControls
            speedMenu
            timeReadout
            Spacer(minLength: 4)
            splitDeleteControls
            if selectedReplaceRange != nil {
                replaceControls
            }
        }
        .padding(.horizontal, Theme.Spacing.sm)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var replaceControls: some View {
        if let range = selectedReplaceRange {
            HStack(spacing: 6) {
                Text("\(formatTime(range.start))–\(formatTime(range.end))")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(canReplaceSelection ? Theme.Light.textPrimary : Theme.danger)
                Button(QreataL10n.tr("transport.replaceTake"), action: onReplaceSelection)
                    .buttonStyle(.qreataCompact)
                    .disabled(!canReplaceSelection)
                    .help(canReplaceSelection
                          ? QreataL10n.tr("transport.replaceTakeHint")
                          : QreataL10n.tr("transport.replaceTakeCrossesCut"))
                Button {
                    selectedReplaceRange = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(CircularSecondaryButtonStyle(diameter: 24))
                .help(QreataL10n.tr("transport.clearSelection"))
            .accessibilityLabel(QreataL10n.tr("transport.clearSelection"))
            }
        } else {
            Text(QreataL10n.tr("transport.replaceTakeSelectHint"))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.Light.textMuted)
                .lineLimit(1)
                .help(QreataL10n.tr("transport.replaceTakeSelectHint"))
        }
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

    private var speedMenu: some View {
        Menu {
            ForEach(Self.speeds, id: \.self) { speed in
                Button {
                    player.playbackRate = speed
                } label: {
                    if player.playbackRate == speed {
                        Label(Self.speedLabel(speed), systemImage: "checkmark")
                    } else {
                        Text(Self.speedLabel(speed))
                    }
                }
            }
        } label: {
            Text(Self.speedLabel(player.playbackRate))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.Light.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Theme.Light.panel)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                        .strokeBorder(Theme.Light.line, lineWidth: 1)
                )
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(QreataL10n.tr("transport.speed"))
            .accessibilityLabel(QreataL10n.tr("transport.speed"))
        .pointingCursor()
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

    private var splitDeleteControls: some View {
        HStack(spacing: Theme.Spacing.sm) {
            toolbarTextButton(QreataL10n.tr("transport.split"), action: viewModel.splitAtPlayhead)
            toolbarTextButton(QreataL10n.tr("transport.delete"), action: deleteSelectedSegment)
                .disabled(!canDeleteSelectedSegment)
            if let segment = selectedSegment {
                Button {
                    viewModel.setSegmentMuted(id: segment.id, muted: !segment.muted)
                } label: {
                    Image(systemName: segment.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                }
                .buttonStyle(.qreataCompact)
                .help(QreataL10n.tr(segment.muted ? "transport.unmuteSegment" : "transport.muteSegment"))
                Menu {
                    ForEach([1.0, 1.25, 1.5, 2.0, 3.0, 4.0], id: \.self) { speed in
                        Button("\(String(format: "%g", speed))×") {
                            viewModel.setSegmentSpeed(id: segment.id, speed: speed)
                        }
                    }
                } label: {
                    Text("\(String(format: "%g", segment.speed))×")
                }
                .help(QreataL10n.tr("transport.segmentSpeed"))
            }
        }
    }

    private var selectedSegment: EditSegment? {
        viewModel.state.segments.first { $0.id == selectedSegmentID }
    }

    /// Compact toolbar action — smaller footprint than `SecondaryButtonStyle`, which is
    /// sized for full-width menu-bar/record-setup buttons rather than an inline toolbar.
    private func toolbarTextButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.qreataCompact)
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
