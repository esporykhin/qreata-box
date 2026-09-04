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

    /// Benchmarked on this Mac with `qreata-smoke transcribe --bundled Vendor/Models`
    /// against a 10.75s Russian clip (reference transcript "Раз, два, три, иди сюда,
    /// два."), clearing `~/Library/Caches/<bundle-id>/com.apple.e5rt.e5bundlecache` (the
    /// Core ML/ANE compiled-program cache — confirmed via `du` that it's empty before
    /// each "cold" run and repopulated after) between runs to force genuinely cold
    /// compiles:
    ///
    ///   `base` model, audio+text compute units, cold load / warm load / decode / transcript
    ///   .cpuAndGPU (this default):  7.7s  /  5.1s  / 2.0–4.6s / correct
    ///   .all (previous default):  211.0s  / 15.8s  / 0.8–1.4s / correct
    ///   .cpuOnly:                 177.8s  /  3.9s  / 2.9s     / WRONG ("К" only)
    ///   `tiny` model, .cpuAndGPU:   6.2s  /  3.5s  / 1.1s     / WRONG ("...и десятва.")
    ///
    /// `.cpuOnly` was expected to skip Core ML's per-device compile the same way
    /// `.cpuAndGPU` does, but measured just as slow to cold-load as ANE AND produced a
    /// garbled transcript — ruled out on both counts, not just theorized away. `tiny`
    /// loads/decodes a bit faster than `base` but also mistranscribed the reference clip,
    /// so it stays available as an option but isn't the default.
    ///
    /// `.cpuAndGPU` is the accepted tradeoff: ~27x faster cold load than the ANE default
    /// (7.7s vs 211s) — the difference between "usable app" and "looks hung" for a brand
    /// new install — at the cost of somewhat slower decode once warm (RTF ~0.66–1.14 vs
    /// ~1.5 warm-ANE): for Qreata (a few minutes of Russian speech, transcript wanted
    /// "shortly after") the very first transcript matters far more than shaving seconds
    /// off the hundredth one. Mel spectrogram compute is left at WhisperKit's own default
    /// (`.cpuAndGPU`) — this benchmark didn't need to touch it.
    public static let defaultComputeOptions = ModelComputeOptions(audioEncoderCompute: .cpuAndGPU,
                                                                    textDecoderCompute: .cpuAndGPU)

    public let model: String
    public let modelFolder: URL
    public let computeOptions: ModelComputeOptions
    private let bundledResourcesFolder: URL?
    private let fileManager: FileManager

    public init(model: String = WhisperKitEngineLive.defaultModel,
                modelFolder: URL = WhisperKitEngineLive.defaultModelFolder,
                bundledResourcesFolder: URL? = WhisperKitEngineLive.defaultBundledResourcesFolder,
                computeOptions: ModelComputeOptions = WhisperKitEngineLive.defaultComputeOptions,
                fileManager: FileManager = .default) {
        self.model = model
        self.modelFolder = modelFolder
        self.bundledResourcesFolder = bundledResourcesFolder
        self.computeOptions = computeOptions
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

    /// Best-effort background warmup: loads the CoreML pipeline without transcribing
    /// anything, so the *first real* `transcribe()` call hits an already-loaded pipeline
    /// instead of paying that cost inline. With `defaultComputeOptions` (`.cpuAndGPU`,
    /// see its doc comment for the full benchmark) this is now a ~8s cold load rather
    /// than the ~211s the ANE default took, so prewarming is a nice-to-have latency
    /// smoother rather than the load-bearing fix for a 6-minute freeze it used to be —
    /// `TranscriptionSection` shows a real "Готовим модель…" state for whatever wait
    /// remains (first-run-cold-cache or otherwise) instead of assuming prewarm always
    /// wins the race. Call this once, early, off the main actor; swallows all errors (a
    /// real `transcribe()` call will surface the same failure with a proper message if
    /// the model genuinely can't load).
    public func prewarm() async {
        _ = try? await loadPipeline()
    }

    public func transcribe(audioURL: URL, locale: String,
                           progress: @escaping (Double) -> Void) async throws -> Transcript {
        progress(0.05)

        // Checkpoints before/after each slow step (model load, decode) so a cancelled
        // `Task` (e.g. `TranscriptionViewModel.restartWithFreshTranscript` superseding an
        // in-flight run) actually stops here instead of running to completion regardless
        // — WhisperKit's own `transcribe`/pipeline load don't check cancellation
        // internally, so this is the only place that can.
        try Task.checkCancellation()
        let pipe = try await loadPipeline()
        progress(0.4)

        try Task.checkCancellation()
        // `skipSpecialTokens` — without it every segment's text carries Whisper's control
        // markers verbatim ("<|startoftranscript|><|ru|><|transcribe|><|0.00|>…<|endoftext|>"),
        // which would render straight into the transcript panel.
        // `wordTimestamps` — feeds `TranscriptSegment.words` (see `Transcript.swift`) for
        // the strike-word-to-cut editor; `segment.words` timings arrive in the same
        // audio-relative seconds as `segment.start`/`segment.end` below, so they need the
        // same (currently: no-op) mapping to session time as the segment bounds do.
        let language = Self.whisperLanguageCode(fromLocale: locale)
        let decodeOptions = DecodingOptions(task: .transcribe,
                                            language: language,
                                            detectLanguage: language == nil,
                                            skipSpecialTokens: true,
                                            wordTimestamps: true)
        let results = try await pipe.transcribe(audioPath: audioURL.path, decodeOptions: decodeOptions)
        progress(0.9)

        try Task.checkCancellation()
        guard !results.isEmpty else { throw WhisperKitTranscriptionError.emptyResult }

        let rawSegments = results.flatMap { result in
            result.segments.map { segment -> TranscriptSegment in
                let words = segment.words?.compactMap { word -> TranscriptWord? in
                    let text = word.word.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return nil }
                    return TranscriptWord(start: Double(word.start), end: Double(word.end), text: text)
                }
                return TranscriptSegment(start: Double(segment.start), end: Double(segment.end),
                                         text: segment.text, words: words)
            }
        }
        let segments = SegmentPostProcessing.process(rawSegments)
        progress(1.0)
        let detected = results.first?.language.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedLocale = language == nil && detected?.isEmpty == false ? detected! : locale
        return Transcript(locale: resolvedLocale, segments: segments, createdAt: ISO8601DateFormatter().string(from: Date()))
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
                                      computeOptions: computeOptions,
                                      verbose: false, download: false)
        case .download(let base):
            try? fileManager.createDirectory(at: base, withIntermediateDirectories: true)
            // `downloadBase`, NOT `modelFolder`: passing `modelFolder` makes WhisperKit
            // treat the path as an already-populated model directory and skip downloading
            // entirely (it then fails with "Model file not found at
            // .../MelSpectrogram.mlmodelc"). `downloadBase` is the root WhisperKit's own
            // HubApi downloader populates on first use and reuses after.
            config = WhisperKitConfig(model: model, downloadBase: base,
                                      computeOptions: computeOptions,
                                      verbose: false, download: true)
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
    static func whisperLanguageCode(fromLocale locale: String) -> String? {
        let normalized = locale.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty, normalized != "auto", normalized != "system" else { return nil }
        return String(normalized.split(separator: "-").first ?? Substring(normalized))
    }
}
