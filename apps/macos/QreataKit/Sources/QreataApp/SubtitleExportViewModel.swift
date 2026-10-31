import Combine
import EditModel
import Foundation
import Transcription

/// Separate from movie export: saving subtitles never emits firstExport measurement.
@MainActor
final class SubtitleExportViewModel: ObservableObject {
    enum Phase: Equatable { case idle, saved(URL), failed(String) }
    @Published private(set) var phase: Phase = .idle
    private let savePanel: @MainActor (String) -> URL?
    private let write: (Data, URL) throws -> Void

    init(savePanel: @escaping @MainActor (String) -> URL? = SubtitleExportViewModel.presentSavePanel,
         write: @escaping (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }) {
        self.savePanel = savePanel
        self.write = write
    }

    func start(transcript: Transcript?, state: EditState, suggestedName: String) {
        phase = .idle
        do {
            guard let transcript else { throw SubRipExporter.Failure.missingTranscript }
            let contents = try SubRipExporter.string(transcript: transcript, state: state)
            guard let url = savePanel(suggestedName) else { return }
            guard url.isFileURL else { throw CocoaError(.fileWriteUnsupportedScheme) }
            try write(Data(contents.utf8), url)
            phase = .saved(url)
        } catch let failure as SubRipExporter.Failure {
            let key: String
            switch failure {
            case .missingTranscript: key = "subtitles.missingTranscript"
            case .unalignedTranscript: key = "subtitles.unalignedTranscript"
            case .wordTimingsRequired: key = "subtitles.wordTimingsRequired"
            case .microphoneEdits: key = "subtitles.microphoneEdits"
            case .invalidTiming: key = "subtitles.invalidTiming"
            case .noSpeech: key = "subtitles.noSpeech"
            }
            phase = .failed(QreataL10n.tr(key))
        } catch {
            phase = .failed(QreataL10n.format("subtitles.writeFailed", error.localizedDescription))
        }
    }
}
