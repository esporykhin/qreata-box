import EditModel
import SwiftUI
import Transcription

/// «Обрезка» tool's one-click cleanup cards — «Молчания» (energy-based silence
/// detection over the same `MicSampleReaderLive` samples `TimelineView`'s waveform lane
/// already reads) and «Слова-паразиты» (`FillerWordDetector` over the project's
/// `Transcript`). Both cards' candidate lists are recomputed on every render against the
/// *current* kept segments via `CleanupPlanner.remaining`, so a click that removes some
/// of them immediately shrinks the counts shown (no separate "re-analyze" step needed —
/// `viewModel.state` changing is what drives the recompute). Each card's button applies
/// through `EditorViewModel.removeSourceRanges` — one atomic undo step per click.
struct CutSection: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var player: PlayerController
    @ObservedObject var transcription: TranscriptionViewModel
    @ObservedObject var sampleReader: MicSampleReaderLive

    /// `nil` while the mic-samples read is in flight (usually near-instant — the reader
    /// caches per project and `TimelineView`'s waveform lane has often already primed
    /// it); `[]` once finished for a project whose mic file is empty/unreadable.
    @State private var micSamples: [Float]?
    /// Which `.review`-confidence filler-word candidates are opt-in checked — keyed by
    /// `ReviewItem.id`, not index, so a re-render after a cut (which can drop some
    /// candidates out of `reviewItems` entirely) doesn't silently re-check a different
    /// row that happens to land on a stale index.
    @State private var selectedReviewIDs: Set<String> = []

    private static let silenceSettings = SilenceDetector.Settings()
    private static let fillerDetector = FillerWordDetector()

    var body: some View {
        Group {
            if let micURL {
                if let micSamples {
                    silenceCard(samples: micSamples)
                    fillerCard
                } else {
                    loadingCard
                        .task(id: micURL) {
                            self.micSamples = await sampleReader.samples(forMicURL: micURL)
                        }
                }
            } else {
                noMicCard
            }
        }
    }

    private var micURL: URL? {
        viewModel.microphonePlaybackURL
    }

    // MARK: - Молчания

    private func silenceRanges(samples: [Float]) -> [TimeRange] {
        guard !samples.isEmpty else { return [] }
        let duration = viewModel.manifest.durationSeconds
        let raw: [TimeRange]
        if let speechRanges = transcriptSpeechRanges, !speechRanges.isEmpty {
            raw = SilenceDetector.ranges(speechRanges: speechRanges, duration: duration,
                                         settings: Self.silenceSettings)
        } else {
            raw = SilenceDetector.ranges(samples: samples,
                                         sampleRate: MicSampleReaderLive.samplesPerSecond,
                                         micLeadIn: player.micLeadIn, duration: duration,
                                         settings: Self.silenceSettings)
        }
        return CleanupPlanner.remaining(ranges: raw, segments: viewModel.state.segments)
    }

    /// Prefer word timings when available, falling back per segment for legacy
    /// transcripts. This prevents quiet speech from being classified as silence merely
    /// because a particular microphone's absolute gain is below the energy threshold.
    private var transcriptSpeechRanges: [TimeRange]? {
        guard case .done(let transcript) = transcription.phase else { return nil }
        return transcript.segments.flatMap { segment -> [TimeRange] in
            if let words = segment.words, !words.isEmpty {
                return words.map { TimeRange(start: $0.start, end: $0.end) }
            }
            return [TimeRange(start: segment.start, end: segment.end)]
        }
    }

    private func silenceCard(samples: [Float]) -> some View {
        let ranges = silenceRanges(samples: samples)
        return VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Theme.sectionHeader(QreataL10n.tr("effects.silences"), icon: "waveform.slash")

            Text(ranges.isEmpty
                 ? QreataL10n.tr("effects.noSilences")
                 : QreataL10n.format("effects.foundSilences", ranges.count, formattedSeconds(totalDuration(ranges))))
                .font(.caption)
                .foregroundStyle(.secondary)

            Button(QreataL10n.tr("effects.removeSilences")) {
                viewModel.removeSourceRanges(ranges)
            }
            .buttonStyle(.qreataSecondary)
            .disabled(ranges.isEmpty)
        }
        .qreataSectionCard()
    }

    // MARK: - Слова-паразиты

    private struct ReviewItem: Identifiable {
        let id: String
        let matchedText: String
        let reason: String
        let remainingRanges: [TimeRange]

        var duration: Double {
            remainingRanges.reduce(0) { $0 + max(0, $1.end - $1.start) }
        }
    }

    /// `nil` until transcription finishes (`.done`) — the filler-word card shows a
    /// "still transcribing" message instead of empty/zero results in every other phase.
    private var fillerAnalysis: FillerWordAnalysis? {
        guard case .done(let transcript) = transcription.phase else { return nil }
        return Self.fillerDetector.analyze(transcript.segments, duration: viewModel.manifest.durationSeconds)
    }

    private var highConfidenceRanges: [TimeRange] {
        guard let fillerAnalysis else { return [] }
        return CleanupPlanner.remaining(ranges: fillerAnalysis.deletionRanges, segments: viewModel.state.segments)
    }

    /// Count of surviving `.high`-confidence *candidates* (one per detected filler word),
    /// not `highConfidenceRanges.count` — that list is post-merge/post-clip, so two
    /// adjacent words merging into one padded range (or a range getting split by an
    /// intervening cut) would under/over-count against what was actually detected.
    private var highConfidenceCount: Int {
        guard let fillerAnalysis else { return 0 }
        let candidateRanges = fillerAnalysis.candidates.filter { $0.confidence == .high }.map(\.range)
        return CleanupPlanner.survivingCount(ranges: candidateRanges, segments: viewModel.state.segments)
    }

    /// `.review`-confidence candidates still relevant against the current segments
    /// (already-cut ones drop out), each carrying only the portion of its range that's
    /// still actually present to remove.
    private var reviewItems: [ReviewItem] {
        guard let fillerAnalysis else { return [] }
        let segments = viewModel.state.segments
        return fillerAnalysis.candidates.compactMap { candidate -> ReviewItem? in
            guard candidate.confidence == .review else { return nil }
            let remaining = CleanupPlanner.remaining(ranges: [candidate.range], segments: segments)
            guard !remaining.isEmpty else { return nil }
            let id = "\(candidate.segmentIndex)-\(candidate.range.start)-\(candidate.matchedText)"
            return ReviewItem(id: id, matchedText: candidate.matchedText, reason: candidate.reason,
                              remainingRanges: remaining)
        }
    }

    private var selectedReviewItems: [ReviewItem] {
        reviewItems.filter { selectedReviewIDs.contains($0.id) }
    }

    /// What clicking «Убрать слова-паразиты» right now would remove — every `.high`-
    /// confidence range (applied automatically) plus whichever `.review` rows are
    /// currently checked (opt-in). The card's own "N слов" / "M,M сек" text always
    /// describes this exact set, so the number on screen matches what the button does.
    private var fillerRemovalRanges: [TimeRange] {
        highConfidenceRanges + selectedReviewItems.flatMap(\.remainingRanges)
    }

    private var fillerCount: Int {
        highConfidenceCount + selectedReviewItems.count
    }

    @ViewBuilder
    private var fillerCard: some View {
        if let fillerAnalysis {
            fillerCardContent(fillerAnalysis)
        } else {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Theme.sectionHeader(QreataL10n.tr("effects.fillers"), icon: "text.bubble")
                Text(QreataL10n.tr("effects.transcriptPreparing"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .qreataSectionCard()
        }
    }

    private func fillerCardContent(_ analysis: FillerWordAnalysis) -> some View {
        let items = reviewItems
        return VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Theme.sectionHeader(QreataL10n.tr("effects.fillers"), icon: "text.bubble")

            Text(fillerCount == 0
                 ? QreataL10n.tr("effects.noFillers")
                 : QreataL10n.format("effects.foundFillers", fillerCount, formattedSeconds(totalDuration(fillerRemovalRanges))))
                .font(.caption)
                .foregroundStyle(.secondary)

            Button(QreataL10n.tr("effects.removeFillers")) {
                let ranges = fillerRemovalRanges
                viewModel.removeSourceRanges(ranges)
                selectedReviewIDs.removeAll()
            }
            .buttonStyle(.qreataSecondary)
            .disabled(fillerRemovalRanges.isEmpty)

            if !items.isEmpty {
                Theme.Light.separator
                Text(QreataL10n.tr("effects.needsReview"))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach(items) { item in
                    Toggle(isOn: reviewBinding(for: item.id)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("«\(item.matchedText)»")
                                .font(.system(size: 12, weight: .medium))
                            Text(item.reason)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .qreataSectionCard()
    }

    private func reviewBinding(for id: String) -> Binding<Bool> {
        Binding(
            get: { selectedReviewIDs.contains(id) },
            set: { isOn in
                if isOn { selectedReviewIDs.insert(id) } else { selectedReviewIDs.remove(id) }
            }
        )
    }

    // MARK: - Graceful states

    private var noMicCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Theme.sectionHeader(QreataL10n.tr("effects.cut"), icon: "scissors")
            Text(QreataL10n.tr("effects.noMicrophoneTrack"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .qreataSectionCard()
    }

    private var loadingCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Theme.sectionHeader(QreataL10n.tr("effects.cut"), icon: "scissors")
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(QreataL10n.tr("effects.analyzingTrack"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .qreataSectionCard()
    }

    // MARK: - Formatting helpers

    private func totalDuration(_ ranges: [TimeRange]) -> Double {
        ranges.reduce(0) { $0 + max(0, $1.end - $1.start) }
    }

    private func formattedSeconds(_ seconds: Double) -> String {
        String(format: "%.1f", max(0, seconds)).replacingOccurrences(of: ".", with: ",")
    }

    /// Russian grammatical number agreement for a count-preceded noun (e.g. "1
    /// молчание", "2 молчания", "5 молчаний") — standard one/few/many split on the last
    /// one/two digits.
    private func russianForm(_ count: Int, _ one: String, _ few: String, _ many: String) -> String {
        let mod100 = count % 100
        let mod10 = count % 10
        if mod100 >= 11 && mod100 <= 14 { return many }
        switch mod10 {
        case 1: return one
        case 2, 3, 4: return few
        default: return many
        }
    }
}
