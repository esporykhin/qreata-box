import EditModel
import SwiftUI

/// Waveform lane: mic-track amplitude bars per edited segment, muted before the playhead
/// and accent-tinted once the playhead has passed them — mirrors a typical NLE's
/// played/unplayed waveform coloring. Raw samples come from `MicSampleReaderLive` (async,
/// cached per project); turning them into normalized peak buckets for a given segment's
/// pixel width is `EditModel.WaveformPlan`, fully pure/tested. `TimelineView` only mounts
/// this lane when the project has a mic track at all.
struct WaveformLane: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var player: PlayerController
    let geometry: TimelineGeometry
    let micURL: URL
    @ObservedObject var sampleReader: MicSampleReaderLive

    /// Loaded once per `micURL` via `.task(id:)` below and cached by `sampleReader` itself
    /// — this `@State` just holds the result for `Canvas` to read synchronously on redraw
    /// (a `Canvas` closure can't `await`).
    @State private var samples: [Float] = []

    static let height: CGFloat = 28
    /// Target on-screen bar pitch — roughly one bar every 3pt of segment width, close
    /// enough to a continuous waveform without drawing more bars than pixels can resolve.
    private static let barPitch: CGFloat = 3
    private static let barWidthFraction: CGFloat = 0.6

    var body: some View {
        let segments = viewModel.state.segments
        let rects = geometry.segmentRects(segments: segments, height: Self.height)
        let rectsByID = Dictionary(uniqueKeysWithValues: rects.map { ($0.id, $0.rect) })
        let playheadX = geometry.x(forEdited: viewModel.playheadEdited)

        return Canvas { context, _ in
            guard !samples.isEmpty else { return }
            for segment in segments {
                guard let rect = rectsByID[segment.id] else { continue }
                drawSegment(segment, rect: rect, playheadX: playheadX, context: context)
            }
        }
        .frame(height: Self.height)
        .task(id: micURL) {
            samples = await sampleReader.samples(forMicURL: micURL)
        }
    }

    private func drawSegment(_ segment: EditSegment, rect: CGRect, playheadX: CGFloat, context: GraphicsContext) {
        guard rect.width > 0 else { return }
        let bucketCount = max(1, Int((rect.width / Self.barPitch).rounded()))
        let range = WaveformPlan.sampleRange(sessionStart: segment.start, sessionEnd: segment.end,
                                             micLeadIn: player.micLeadIn,
                                             sampleRate: MicSampleReaderLive.samplesPerSecond,
                                             totalSamples: samples.count)
        guard range.upperBound > range.lowerBound else { return }
        let peaks = WaveformPlan.buckets(samples: Array(samples[range]), bucketCount: bucketCount)
        guard !peaks.isEmpty else { return }

        let slotWidth = rect.width / CGFloat(peaks.count)
        let barWidth = max(1, slotWidth * Self.barWidthFraction)
        let midY = rect.midY

        for (index, peak) in peaks.enumerated() {
            let x = rect.minX + slotWidth * (CGFloat(index) + 0.5)
            let barHeight = max(1, CGFloat(peak) * rect.height)
            let color = x <= playheadX ? Theme.accent.opacity(0.85) : Theme.Light.textMuted.opacity(0.5)
            let bar = CGRect(x: x - barWidth / 2, y: midY - barHeight / 2, width: barWidth, height: barHeight)
            context.fill(Path(roundedRect: bar, cornerRadius: barWidth / 2), with: .color(color))
        }
    }
}
