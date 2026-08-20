import EditModel
import SwiftUI
import Transcription

/// Word-token lane: transcript segments broken into per-segment word chips. v1 has no
/// per-word timestamps yet (they arrive in a later task), so each chip's frame is a
/// proportional slice of its segment's *edited*-time span — see `WordTokenPlan`'s doc
/// comment. Tapping a chip seeks the playhead to that chip's midpoint. `TimelineView`
/// only mounts this lane once `TranscriptionViewModel.phase` is `.done`.
struct WordTokenLane: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var player: PlayerController
    let geometry: TimelineGeometry
    let transcript: Transcript

    static let height: CGFloat = 20

    var body: some View {
        let inputs = transcript.segments.map {
            WordTokenPlan.SegmentInput(start: $0.start, end: $0.end, text: $0.text)
        }
        let chips = WordTokenPlan.chips(segments: inputs, editSegments: viewModel.state.segments,
                                        xForEdited: geometry.x(forEdited:))

        return ZStack(alignment: .topLeading) {
            ForEach(Array(chips.enumerated()), id: \.offset) { _, chip in
                chipView(chip)
            }
        }
        .frame(height: Self.height)
    }

    /// One chip: a small rounded-rect pill clipped to its (proportional) slot width, so
    /// long words in a narrow slot truncate rather than overlap their neighbor.
    private func chipView(_ chip: WordTokenPlan.Chip) -> some View {
        let width = max(chip.width - 2, 1)
        return Text(chip.text)
            .font(.system(size: 9, weight: .medium))
            .foregroundStyle(Theme.Light.textPrimary)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 3)
            .frame(width: width, height: Self.height - 4, alignment: .leading)
            .background(Theme.Light.surface)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(Theme.Light.line, lineWidth: 1)
            )
            .position(x: chip.x + chip.width / 2, y: Self.height / 2)
            .contentShape(Rectangle())
            .onTapGesture {
                player.seek(toEdited: chip.seekEditedTime, precise: true)
            }
    }
}
