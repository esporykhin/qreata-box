import Foundation
import WhisperKit

/// Errors surfaced by `WhisperKitEngineLive`.
public enum WhisperKitTranscriptionError: Error, CustomStringConvertible {
    /// The bundled model (shipped inside `Qreata.app/Contents/Resources/Models`) failed
    /// to load — this is a local/on-disk problem, not a network one, so the message must
    /// not blame the internet.
    case modelUnavailableBundled(String)
    /// No bundled model was found, and the fallback download (WhisperKit's own HubApi
    /// downloader, dev-workflow-only) failed — this IS a network/connectivity problem.
    case modelUnavailableDownload(String)
    case emptyResult

    public var description: String {
        switch self {
        case .modelUnavailableBundled(let message):
            "Не удалось загрузить встроенную модель распознавания речи: \(message)"
        case .modelUnavailableDownload(let message):
            "Не удалось загрузить модель распознавания речи (проверьте подключение к интернету при первом запуске): \(message)"
        case .emptyResult:
            "Распознавание речи не вернуло результат"
        }
    }
}

/// On-device transcription via WhisperKit (argmaxinc/WhisperKit) — CoreML Whisper,
/// pure compute, no TCC/usage-description prompt (unlike `Speech`/`SFSpeechRecognizer`,
/// which this replaced — see `.superpowers/sdd/transcription-report.md` for why).
///
/// Model resolution (see `ModelLocation`/`ModelLocationResolver`): when running inside
/// `Qreata.app`, the model + tokenizer are bundled at `Contents/Resources/Models`
/// (populated at build time by `scripts/fetch-model.sh` + `scripts/make-app.sh`) and
/// loaded from there with `download: false` — fully offline, no network access at
/// runtime at all. When that folder isn't present (e.g. `swift run`/the smoke CLI outside
/// the .app bundle), this falls back to WhisperKit's own lazy HubApi download into
/// `modelFolder`, defaulting to `~/Library/Application Support/Qreata/Models`, reused
/// from there on every later run/launch — a dev-workflow convenience, not what ships.
///
/// Not unit-tested — thin CoreML/network plumbing exercised by the `qreata-smoke
/// transcribe` E2E command. Segment merging (the part worth unit-testing) lives in
/// `SegmentPostProcessing`, and model-location resolution (also worth unit-testing, and
/// pure) lives in `ModelLocationResolver` — both of which this calls into.
public final class WhisperKitEngineLive: TranscriptionEngine {
    /// `base` balances speed and Russian/English quality well enough for a first-pass
    /// transcript with timestamps; `qreata-smoke transcribe` is how a bigger model
    /// (`small`) would be evaluated if `base` turns out to be too inaccurate on real
    /// recordings.
    public static let defaultModel = "base"

    public let model: String
    public let modelFolder: URL
    private let bundledResourcesFolder: URL?
    private let fileManager: FileManager

    public init(model: String = WhisperKitEngineLive.defaultModel,
                modelFolder: URL = WhisperKitEngineLive.defaultModelFolder,
                bundledResourcesFolder: URL? = WhisperKitEngineLive.defaultBundledResourcesFolder,
                fileManager: FileManager = .default) {
        self.model = model
        self.modelFolder = modelFolder
        self.bundledResourcesFolder = bundledResourcesFolder
        self.fileManager = fileManager
    }

    public static var defaultModelFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Qreata/Models", isDirectory: true)
    }

    /// `Contents/Resources/Models` when running inside an app bundle; `nil` for
    /// non-bundled executables (`swift run`, `qreata-smoke`, tests) where
    /// `Bundle.main.resourceURL` doesn't point at a real `.app` — `ModelLocationResolver`
    /// treats `nil` the same as "folder missing" and falls back to `.download`.
    public static var defaultBundledResourcesFolder: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("Models", isDirectory: true)
    }

    /// Best-effort background warmup: loads (and specializes on the ANE/GPU) the CoreML
    /// pipeline without transcribing anything, so the *first real* `transcribe()` call
    /// hits an already-loaded/specialized model instead of paying that cost inline.
    /// Measured on this Mac (`qreata-smoke transcribe`, bundled model, cold vs warm):
    /// first-ever load of a given bundled path took ~383s (one-time ANE specialization),
    /// second load ~83s, third+ ~8s — load, not decode, dominates wall time until the ANE
    /// cache is warm. Call this once, early, off the main actor; swallows all errors
    /// (a real `transcribe()` call will surface the same failure with a proper message if
    /// the model genuinely can't load).
    public func prewarm() async {
        _ = try? await loadPipeline()
    }

    public func transcribe(audioURL: URL, locale: String,
                           progress: @escaping (Double) -> Void) async throws -> Transcript {
        progress(0.05)

        let pipe = try await loadPipeline()
        progress(0.4)

        // `skipSpecialTokens` — without it every segment's text carries Whisper's control
        // markers verbatim ("<|startoftranscript|><|ru|><|transcribe|><|0.00|>…<|endoftext|>"),
        // which would render straight into the transcript panel.
        let decodeOptions = DecodingOptions(task: .transcribe,
                                            language: Self.whisperLanguageCode(fromLocale: locale),
                                            skipSpecialTokens: true)
        let results = try await pipe.transcribe(audioPath: audioURL.path, decodeOptions: decodeOptions)
        progress(0.9)

        guard !results.isEmpty else { throw WhisperKitTranscriptionError.emptyResult }

        let rawSegments = results.flatMap { result in
            result.segments.map { segment in
                TranscriptSegment(start: Double(segment.start), end: Double(segment.end), text: segment.text)
            }
        }
        let segments = SegmentPostProcessing.process(rawSegments)
        progress(1.0)
        return Transcript(locale: locale, segments: segments, createdAt: ISO8601DateFormatter().string(from: Date()))
    }

    /// Resolves the model location and loads the CoreML pipeline — shared by
    /// `transcribe()` and `prewarm()` so both go through identical bundled/download
    /// resolution and error mapping.
    private func loadPipeline() async throws -> WhisperKit {
        let location = ModelLocationResolver.resolve(bundledFolder: bundledResourcesFolder, model: model,
                                                       downloadBase: modelFolder, fileManager: fileManager)

        let config: WhisperKitConfig
        switch location {
        case .bundled(let modelFolder, let tokenizerFolder):
            // `modelFolder:`, NOT `downloadBase:` — passing `modelFolder` is exactly the
            // "already-populated model directory, skip downloading" behavior we now want
            // for a bundled model. `download: false` guarantees zero network access.
            config = WhisperKitConfig(model: model, modelFolder: modelFolder.path,
                                      tokenizerFolder: tokenizerFolder,
                                      verbose: false, download: false)
        case .download(let base):
            try? fileManager.createDirectory(at: base, withIntermediateDirectories: true)
            // `downloadBase`, NOT `modelFolder`: passing `modelFolder` makes WhisperKit
            // treat the path as an already-populated model directory and skip downloading
            // entirely (it then fails with "Model file not found at
            // .../MelSpectrogram.mlmodelc"). `downloadBase` is the root WhisperKit's own
            // HubApi downloader populates on first use and reuses after.
            config = WhisperKitConfig(model: model, downloadBase: base, verbose: false, download: true)
        }

        do {
            return try await WhisperKit(config)
        } catch {
            switch location {
            case .bundled:
                throw WhisperKitTranscriptionError.modelUnavailableBundled(error.localizedDescription)
            case .download:
                throw WhisperKitTranscriptionError.modelUnavailableDownload(error.localizedDescription)
            }
        }
    }

    /// WhisperKit expects a bare ISO 639-1 code (`"ru"`), not a BCP-47 tag (`"ru-RU"`).
    static func whisperLanguageCode(fromLocale locale: String) -> String {
        String(locale.split(separator: "-").first ?? Substring(locale)).lowercased()
    }
}
