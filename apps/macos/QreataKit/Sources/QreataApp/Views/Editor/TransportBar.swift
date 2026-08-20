import SwiftUI

/// Floating pill transport control anchored under the preview: a back-to-start button,
/// a big circular accent play/pause button, and a monospaced elapsed/total time
/// readout. Split out of `EditorWindowView` — the play/pause binding, its Space
/// shortcut, and the time formatting all moved verbatim; back-to-start is new (calls
/// straight into `PlayerController.seek(toEdited:)`, same seek the timeline's own
/// scrubbing uses).
struct TransportBar: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var player: PlayerController

    var body: some View {
        HStack(spacing: 14) {
            Button {
                player.seek(toEdited: 0)
            } label: {
                Image(systemName: "gobackward")
            }
            .buttonStyle(.qreataCircularSecondary)
            .help("В начало")

            Button {
                if player.isPlaying {
                    player.pause()
                } else {
                    player.play()
                }
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
            }
            .buttonStyle(.qreataCircularAccent)
            .keyboardShortcut(.space, modifiers: [])

            Text("\(formatTime(viewModel.playheadEdited)) / \(formatTime(viewModel.editedDuration))")
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(
            Capsule(style: .continuous)
                .fill(Theme.Light.surface)
                .overlay(Capsule(style: .continuous).stroke(Theme.Light.line, lineWidth: 1))
                .shadow(color: Theme.Light.shadowColor, radius: 16, y: 4)
        )
    }

    private func formatTime(_ seconds: Double) -> String {
        let clamped = max(0, seconds.isFinite ? seconds : 0)
        let total = Int(clamped.rounded(.down))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
