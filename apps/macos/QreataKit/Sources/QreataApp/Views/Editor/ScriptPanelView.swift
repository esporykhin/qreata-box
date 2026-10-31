import AppKit
import EditModel
import Recorder
import Transcription
import SwiftUI

/// Right-hand script panel: readable transcript text with strike-word-to-cut editing.
/// When a segment carries word-level timestamps (`TranscriptSegment.words`, added once
/// the engine requests `wordTimestamps`), its words render as flowing, individually
/// tappable chips; a segment with no words (older transcripts) falls back to the
/// whole-segment paragraph button used before word timing existed. Clicking a word seeks
/// the preview's playhead; shift-clicking extends the selection from the last-clicked
/// word to the one just clicked (across segment boundaries, in transcript order) — the
/// simplest solid range-selection mechanism available without a text-editing host.
/// Selected words cut via the «Вырезать» button or the Delete key, one atomic
/// `EditorViewModel.removeSourceRanges` call (single undo step); cut words render
/// strikethrough+muted, derived live from `WordCut.isVisible` against the current edit
/// segments — undoing the cut un-strikes them automatically, nothing about "struck" is
/// stored on the word itself.
struct ScriptPanelView: View {
    @ObservedObject var transcription: TranscriptionViewModel
    @ObservedObject var editor: EditorViewModel
    let player: PlayerController
    let onClose: () -> Void

    @StateObject private var subtitleExport = SubtitleExportViewModel()
    @State private var cleanupMessage: String?
    @State private var selectedWordIDs: Set<String> = []
    @State private var selectionAnchor: String?
    /// Backs `.focusable()` on the word list below, so the Delete key
    /// (`.onDeleteCommand`) has something to fire against — SwiftUI only forwards Delete
    /// to a focused view, and a plain `VStack` is never part of the focus/responder chain
    /// on its own. Set on every word tap so selecting a word (which is also how you build
    /// a selection to delete) hands this view keyboard focus at the same time.
    @FocusState private var wordListFocused: Bool

    /// Padding added on both sides of a cut word's `[start, end]` before merging into
    /// removal ranges — same value across every strike-to-cut call, kept as one constant
    /// so `WordCut.removalRanges` call sites can't drift out of sync with each other.
    private static let cutPadding: Double = 0.04

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Rectangle().fill(Theme.Light.line).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    if !transcription.hasMicTrack {
                        Text(QreataL10n.tr("editor.noMicrophoneTrack"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        content
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.Spacing.md)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Light.sidebar)
        .onReceive(NotificationCenter.default.publisher(for: .qreataTranscriptDidChange)) { note in
            guard let changedProject = note.object as? URL,
                  changedProject.standardizedFileURL == editor.projectURL.standardizedFileURL else { return }
            transcription.reloadSavedTranscript()
        }
    }

    private var header: some View {
        HStack {
            Theme.sectionHeader(QreataL10n.tr("editor.script"), icon: "text.bubble")
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.qreataCircularSecondary)
            .help(QreataL10n.tr("editor.closeScript"))
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.sm)
    }

    @ViewBuilder
    private var content: some View {
        switch transcription.phase {
        case .idle:
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text(QreataL10n.tr("editor.transcriptionNotStarted"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(QreataL10n.tr("editor.startTranscription")) {
                    transcription.start()
                }
                .buttonStyle(.qreataPrimary)
            }

        case .running(let progress):
            // `WhisperKitEngineLive.transcribe` reports progress(0.05) right away, then
            // doesn't move again until the CoreML pipeline has finished loading (0.4) —
            // model load, not decode, is what a first-run/cold-cache user actually waits
            // on. Below that threshold a determinate bar sitting still at 5% reads as
            // frozen, so this shows an indeterminate spinner with a caption naming the
            // load step instead; past it, a determinate bar tracks real decode progress.
            VStack(alignment: .leading, spacing: 6) {
                if progress < 0.4 {
                    ProgressView()
                        .controlSize(.small)
                    Text(QreataL10n.tr("editor.preparingSpeech"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView(value: progress)
                    Text(QreataL10n.tr("editor.transcribing"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

        case .done(let transcript):
            doneContent(visibleTranscript(transcript))

        case .failed(let message):
            Text(message)
                .font(.caption)
                .foregroundStyle(Theme.danger)
        }
    }

    private func visibleTranscript(_ transcript: Transcript) -> Transcript {
        Transcript(locale: transcript.locale,
                   segments: TranscriptMapper.visibleSourceSegments(transcript,
                                                                    segments: editor.state.segments),
                   createdAt: transcript.createdAt,
                   timebase: transcript.timebase)
    }

    private func doneContent(_ transcript: Transcript) -> some View {
        let entries = wordEntries(transcript)
        let hasWords = !entries.isEmpty

        return VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            if !transcript.segments.isEmpty {
                Button {
                    selectedWordIDs = []
                    selectionAnchor = nil
                    transcription.restartWithFreshTranscript()
                } label: {
                    Label(QreataL10n.tr("editor.refreshTranscript"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(.qreataSecondary)
                .help(hasWords ? QreataL10n.tr("editor.redetectTranscriptLanguage")
                               : QreataL10n.tr("editor.transcriptNeedsRefresh"))
            }

            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(transcript.segments.enumerated()), id: \.offset) { segIndex, segment in
                    segmentView(segment, segmentIndex: segIndex, entries: entries)
                }
            }
            .focusable()
            .focused($wordListFocused)
            .onDeleteCommand {
                cutSelection(entries: entries)
            }

            if !selectedWordIDs.isEmpty {
                Button {
                    cutSelection(entries: entries)
                } label: {
                    Label(QreataL10n.tr("editor.cut"), systemImage: "scissors")
                }
                .buttonStyle(.qreataSecondary)
            }

            // Full-width, stacked (not side-by-side `HStack`) — the panel is only 280pt
            // wide, and side-by-side these two Russian labels ("Копировать текст",
            // "Убрать слова-паразиты") don't both fit without wrapping mid-word (the
            // live-window bug this replaces). `ScriptPanelActionButtonStyle` also keeps
            // each label single-line via `.lineLimit(1)`/`.fixedSize`.
            VStack(spacing: Theme.Spacing.sm) {
                Toggle(isOn: Binding(get: { editor.captionsEnabled },
                                     set: { editor.setCaptionsEnabled($0) })) {
                    Label(QreataL10n.tr("editor.videoCaptions"), systemImage: "captions.bubble")
                }
                .toggleStyle(QreataToggleStyle())

                Button(action: {
                    FileLog.log("ScriptPanelView: «Копировать текст» tapped")
                    copyFullText(transcript)
                }) {
                    Text(QreataL10n.tr("editor.copyText"))
                }
                .buttonStyle(.qreataScriptPanelAction)

                Button {
                    // Use the original session-time transcript, not visibleTranscript:
                    // the sidecar mapper must apply each edit occurrence exactly once.
                    guard case .done(let original) = transcription.phase else { return }
                    subtitleExport.start(transcript: original, state: editor.state,
                                         suggestedName: editor.projectURL.deletingPathExtension().lastPathComponent)
                } label: {
                    Label(QreataL10n.tr("subtitles.export"), systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.qreataScriptPanelAction)
                .help(QreataL10n.tr("subtitles.help"))

                Button(action: {
                    FileLog.log("ScriptPanelView: «Убрать слова-паразиты» tapped")
                    removeFillers(from: transcript)
                }) {
                    Label(QreataL10n.tr("editor.removeFillers"), systemImage: "scissors")
                }
                .buttonStyle(.qreataScriptPanelAction)
            }
            .disabled(transcript.segments.isEmpty)

            switch subtitleExport.phase {
            case .idle:
                EmptyView()
            case .saved(let url):
                Text(QreataL10n.format("subtitles.saved", url.lastPathComponent))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .failed(let message):
                Text(message)
                    .font(.caption)
                    .foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let cleanupMessage {
                Text(cleanupMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let hint = wordlessHint(transcript) {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(Theme.Light.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Word entries / selection

    /// One tappable word, flattened across every segment that carries word timings, in
    /// transcript order — the flat order is what shift-click range selection walks.
    private struct WordEntry: Identifiable {
        let id: String
        let segmentIndex: Int
        let word: TranscriptWord
    }

    private func wordEntries(_ transcript: Transcript) -> [WordEntry] {
        transcript.segments.enumerated().flatMap { segIndex, segment -> [WordEntry] in
            guard let words = segment.words else { return [] }
            return words.enumerated().map { wordIndex, word in
                WordEntry(id: "\(segIndex)-\(wordIndex)", segmentIndex: segIndex, word: word)
            }
        }
    }

    @ViewBuilder
    private func segmentView(_ segment: TranscriptSegment, segmentIndex: Int, entries: [WordEntry]) -> some View {
        if let words = segment.words, !words.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.formatTimestamp(segment.start))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                FlowLayout(spacing: 4) {
                    ForEach(entries.filter { $0.segmentIndex == segmentIndex }) { entry in
                        wordChip(entry, entries: entries)
                    }
                }
            }
        } else {
            // Older transcript without word timings — whole-segment click-to-seek, same
            // as before word-level editing existed.
            Button {
                player.seek(toEdited: Timeline.editedTime(forSource: segment.start, in: editor.state.segments))
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.formatTimestamp(segment.start))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                    Text(segment.text)
                        .font(.system(size: 13))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .pointingCursor()
        }
    }

    private func wordChip(_ entry: WordEntry, entries: [WordEntry]) -> some View {
        let visible = WordCut.isVisible(word: entry.word, segments: editor.state.segments)
        let selected = selectedWordIDs.contains(entry.id)
        return Text(entry.word.text)
            .font(.system(size: 13))
            .foregroundStyle(visible ? Theme.Light.textPrimary : Theme.Light.textMuted)
            .strikethrough(!visible, color: Theme.Light.textMuted)
            .padding(.horizontal, 3)
            .padding(.vertical, 1)
            .background(selected ? Theme.Light.accentSoft : Color.clear)
            .cornerRadius(3)
            .contentShape(Rectangle())
            .onTapGesture {
                handleWordTap(entry, entries: entries)
            }
            .pointingCursor()
    }

    private func handleWordTap(_ entry: WordEntry, entries: [WordEntry]) {
        if NSEvent.modifierFlags.contains(.shift), let anchor = selectionAnchor {
            selectedWordIDs = selectRange(from: anchor, to: entry.id, entries: entries)
        } else {
            selectedWordIDs = [entry.id]
            selectionAnchor = entry.id
        }
        wordListFocused = true
        player.seek(toEdited: Timeline.editedTime(forSource: entry.word.start, in: editor.state.segments))
    }

    private func selectRange(from anchorID: String, to targetID: String, entries: [WordEntry]) -> Set<String> {
        guard let anchorIndex = entries.firstIndex(where: { $0.id == anchorID }),
              let targetIndex = entries.firstIndex(where: { $0.id == targetID })
        else { return [targetID] }
        let lower = min(anchorIndex, targetIndex)
        let upper = max(anchorIndex, targetIndex)
        return Set(entries[lower...upper].map(\.id))
    }

    private func cutSelection(entries: [WordEntry]) {
        let words = entries.filter { selectedWordIDs.contains($0.id) }.map(\.word)
        guard !words.isEmpty else { return }
        _ = editor.removeSourceRanges(WordCut.removalRanges(words: words, padding: Self.cutPadding))
        selectedWordIDs = []
        selectionAnchor = nil
    }

    // MARK: - Cleanup actions

    private func copyFullText(_ transcript: Transcript) {
        let text = transcript.segments.map(\.text).joined(separator: " ")
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        // Silent success reads as "the button does nothing" — always confirm visibly.
        cleanupMessage = QreataL10n.tr("editor.copied")
    }

    /// Runs `analysis.deletionRanges` through `CleanupPlanner.remaining` against the
    /// *current* kept segments before applying — same as `CutSection`'s filler card.
    /// Without this, re-clicking after an earlier cut re-applies ranges that no longer
    /// exist in `editor.state.segments` (a no-op remove, but still counted), so «Удалено:
    /// N» would report stale numbers instead of what actually changed this click.
    private func removeFillers(from transcript: Transcript) {
        let analysis = FillerWordDetector().analyze(
            transcript.segments,
            duration: editor.manifest.durationSeconds
        )
        let segments = editor.state.segments
        let ranges = CleanupPlanner.remaining(ranges: analysis.deletionRanges, segments: segments)
        let applied = editor.removeSourceRanges(ranges)
        let highConfidenceRanges = analysis.candidates.filter { $0.confidence == .high }.map(\.range)
        let removedCount = CleanupPlanner.survivingCount(ranges: highConfidenceRanges, segments: segments)
        let reviewCount = analysis.candidates.filter { $0.confidence == .review }.count
        cleanupMessage = cleanupResult(applied: applied,
                                       removedCount: removedCount,
                                       reviewCount: reviewCount)
    }

    private func cleanupResult(applied: Bool, removedCount: Int, reviewCount: Int) -> String {
        guard applied else {
            return reviewCount == 0 ? QreataL10n.tr("effects.noFillers") : QreataL10n.format("effects.reviewCount", reviewCount)
        }
        return reviewCount == 0
            ? QreataL10n.format("effects.removedFragments", removedCount)
            : QreataL10n.format("effects.removedAndReview", removedCount, reviewCount)
    }

    /// Legacy transcripts (recorded before word timestamps existed) can only be cleaned
    /// at whole-segment granularity — surface why, and what unlocks precise cleanup.
    private func wordlessHint(_ transcript: Transcript) -> String? {
        transcript.segments.contains(where: { $0.words?.isEmpty == false })
            ? nil
            : QreataL10n.tr("effects.wordlessHint")
    }

    private static func formatTimestamp(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

/// Minimal left-to-right, top-to-bottom wrapping layout for word chips — SwiftUI has no
/// built-in flow container, and word chips need to wrap like running text rather than
/// stack in a fixed grid. Only handles horizontal wrapping within the proposed width;
/// doesn't attempt trailing-edge justification or RTL.
private struct FlowLayout: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        y += rowHeight
        return CGSize(width: maxWidth.isFinite ? maxWidth : x, height: y)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = bounds.minX
        var y: CGFloat = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
