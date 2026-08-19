import AppKit
import Transcription
import SwiftUI

/// "Транскрипт" tab content: shows background-transcription progress while it runs, a
/// scrollable timestamped segment list (clicking a segment seeks the preview's
/// playhead) once done, an error message on failure, or a "no mic track" notice.
/// `player` is used only to seek on tap — the panel doesn't otherwise drive playback.
///
/// Un-carded (no `qreataSectionCard()` wrapper) since this is now the sole content of
/// its own tab (`EditorPanelTab.transcript`), not one card competing for space among
/// several — giving the segment list the full tab width and height to breathe, per the
/// user's report that transcription belonged on its own tab.
struct TranscriptionSection: View {
    @ObservedObject var transcription: TranscriptionViewModel
    @ObservedObject var editor: EditorViewModel
    let player: PlayerController
    @State private var cleanupMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            Theme.sectionHeader("Расшифровка", icon: "text.bubble")

            if !transcription.hasMicTrack {
                Text("Нет дорожки микрофона")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                content
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch transcription.phase {
        case .idle:
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text("Расшифровка ещё не запущена")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Начать расшифровку") {
                    transcription.start()
                }
                .buttonStyle(.qreataPrimary)
            }

        case .running(let progress):
            // `WhisperKitEngineLive.transcribe` reports progress(0.05) right away, then
            // doesn't move again until the CoreML pipeline has finished loading (0.4) —
            // model load, not decode, is what a first-run/cold-cache user actually waits
            // on (see `WhisperKitEngineLive.defaultComputeOptions`). Below that threshold
            // a determinate bar sitting still at 5% reads as frozen, so this shows an
            // indeterminate spinner with a caption naming the load step instead; past it,
            // a determinate bar tracks real decode progress.
            VStack(alignment: .leading, spacing: 6) {
                if progress < 0.4 {
                    ProgressView()
                        .controlSize(.small)
                    Text("Готовим модель распознавания речи (обычно несколько секунд, чуть дольше при первом запуске)…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView(value: progress)
                    Text("Расшифровываем речь…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

        case .done(let transcript):
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(transcript.segments.enumerated()), id: \.offset) { _, segment in
                            Button {
                                player.seek(toEdited: segment.start)
                            } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    Text(Self.formatTimestamp(segment.start))
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                    Text(segment.text)
                                        .font(.caption)
                                        .foregroundStyle(.primary)
                                        .multilineTextAlignment(.leading)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 220)

                HStack {
                    Button("Копировать текст", action: { copyFullText(transcript) })
                        .buttonStyle(.qreataSecondary)
                    Button(action: { removeFillers(from: transcript) }) {
                        Label("Убрать слова-паразиты", systemImage: "scissors")
                    }
                    .buttonStyle(.qreataSecondary)
                }
                .disabled(transcript.segments.isEmpty)

                if let cleanupMessage {
                    Text(cleanupMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

        case .failed(let message):
            Text(message)
                .font(.caption)
                .foregroundStyle(Theme.danger)
        }
    }

    private func copyFullText(_ transcript: Transcript) {
        let text = transcript.segments.map(\.text).joined(separator: " ")
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func removeFillers(from transcript: Transcript) {
        let analysis = FillerWordDetector().analyze(
            transcript.segments,
            duration: editor.manifest.durationSeconds
        )
        let applied = editor.removeSourceRanges(analysis.deletionRanges)
        let reviewCount = analysis.candidates.filter { $0.confidence == .review }.count
        cleanupMessage = cleanupResult(applied: applied,
                                       removedCount: analysis.deletionRanges.count,
                                       reviewCount: reviewCount)
    }

    private func cleanupResult(applied: Bool, removedCount: Int, reviewCount: Int) -> String {
        guard applied else {
            return reviewCount == 0 ? "Слов-паразитов не найдено" : "На проверку: \(reviewCount)"
        }
        return reviewCount == 0
            ? "Удалено фрагментов: \(removedCount)"
            : "Удалено: \(removedCount), на проверку: \(reviewCount)"
    }

    private static func formatTimestamp(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
