import EditModel
import Foundation
import Recorder
import Transcription

/// Drives the editor's "Расшифровка" panel: on `start()`, either loads an
/// already-saved `transcript.json` or runs `engine` over the project's mic track in the
/// background (not blocking the editor UI), saving the result once it succeeds. Injected
/// `TranscriptionEngine` so this is testable with a fake — no Speech-framework/AVFoundation
/// dependency in tests.
@MainActor
public final class TranscriptionViewModel: ObservableObject {
    public enum Phase: Equatable {
        case idle
        case running(progress: Double)
        case done(Transcript)
        case failed(String)
    }

    @Published public private(set) var phase: Phase = .idle

    private let projectURL: URL
    private let manifest: ProjectManifest
    private let store: ProjectStore
    private let engine: TranscriptionEngine
    private let locale: String
    private let microphoneURL: URL?
    private var runningTask: Task<Void, Never>?

    public init(projectURL: URL, manifest: ProjectManifest, store: ProjectStore = ProjectStore(),
                engine: TranscriptionEngine = WhisperKitEngineLive(), locale: String = "ru-RU",
                microphoneURL: URL? = nil) {
        self.projectURL = projectURL
        self.manifest = manifest
        self.store = store
        self.engine = engine
        self.locale = locale
        self.microphoneURL = microphoneURL
    }

    /// Whether there's a mic track to transcribe at all — the panel shows "Нет дорожки
    /// микрофона" instead of a progress/transcript UI when this is `false`.
    public var hasMicTrack: Bool {
        manifest.micFile != nil || manifest.hasChunkTimeline(for: .microphone)
    }

    /// Loads a saved transcript if one exists; otherwise, when there's a mic track,
    /// starts background transcription. A no-op if already running or already done —
    /// safe to call from `onAppear` without guarding at the call site.
    public func start() {
        guard phase == .idle else { return }
        guard hasMicTrack else { return }

        if store.hasTranscript(at: projectURL), let saved = try? store.loadTranscript(from: projectURL) {
            phase = .done(loadedOrMigrated(saved))
            return
        }

        guard let micURL = microphoneURL
            ?? manifest.micFile.map({ self.store.mediaURL(in: self.projectURL, file: $0) }) else {
            phase = .failed("Не удалось подготовить дорожку микрофона")
            return
        }
        phase = .running(progress: 0)

        let engine = self.engine
        let store = self.store
        let projectURL = self.projectURL
        let locale = self.locale
        let manifest = self.manifest

        runningTask = Task { [weak self] in
            do {
                let transcript = try await engine.transcribe(audioURL: micURL, locale: locale) { fraction in
                    Task { @MainActor in self?.updateProgress(fraction) }
                }
                // Whisper reports times in mic-FILE seconds; shift once, here, to session
                // time before ever saving/showing this transcript — see `MicTimebase`'s
                // doc comment and `Transcript.timebase`.
                let shifted = MicTimebase.shiftedToSessionTime(transcript, leadIn: MicLeadInRecovery.leadIn(manifest: manifest))
                try? store.saveTranscript(shifted, to: projectURL)
                await MainActor.run { self?.phase = .done(shifted) }
            } catch is CancellationError {
                // A cancelled run (superseded by `restartWithFreshTranscript`, which has
                // already moved `phase` on to `.idle`/a fresh `.running`) is not a
                // failure — surfacing `.failed` here would clobber whatever the newer run
                // already put in `phase`, so this is a silent no-op.
            } catch {
                await MainActor.run {
                    self?.phase = .failed("Не удалось расшифровать речь: \(error.localizedDescription)")
                }
            }
        }
    }

    /// A saved transcript predating `Transcript.timebase` still has its segments/words in
    /// raw mic-file time. Migrates it to session time once (stamping the marker) and
    /// re-saves it so this only happens the first time the project is opened after the
    /// fix — an already-marked transcript (new saves, or an already-migrated one) is
    /// returned unchanged.
    private func loadedOrMigrated(_ saved: Transcript) -> Transcript {
        guard !MicTimebase.alreadyShifted(saved) else { return saved }
        let migrated = MicTimebase.shiftedToSessionTime(saved, leadIn: MicLeadInRecovery.leadIn(manifest: manifest))
        try? store.saveTranscript(migrated, to: projectURL)
        return migrated
    }

    private func updateProgress(_ fraction: Double) {
        guard case .running = phase else { return }
        phase = .running(progress: fraction)
    }

    /// «Обновить транскрипт» — deletes the saved `transcript.json` (an old transcript
    /// with no word timings) and re-runs the engine from scratch. Any in-flight run is
    /// cancelled first so its eventual `.done`/`.failed` write can't race the fresh one.
    public func restartWithFreshTranscript() {
        runningTask?.cancel()
        runningTask = nil
        try? store.deleteTranscript(at: projectURL)
        phase = .idle
        start()
    }

    /// Reloads a transcript produced by background Add Clip post-processing without
    /// restarting recognition for the whole project.
    public func reloadSavedTranscript() {
        guard store.hasTranscript(at: projectURL),
              let saved = try? store.loadTranscript(from: projectURL) else { return }
        runningTask?.cancel()
        runningTask = nil
        phase = .done(loadedOrMigrated(saved))
    }

    /// Test seam: awaits the in-flight transcription task, if any, so a test can observe
    /// `phase` once it's settled. Production code never awaits this — `start()` fires the
    /// task and returns immediately so opening the editor never blocks on transcription.
    func waitForRunningTask() async {
        await runningTask?.value
    }
}
