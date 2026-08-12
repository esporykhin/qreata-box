import Foundation

/// Where `WhisperKitEngineLive` should get its CoreML model + tokenizer from: either
/// already sitting inside the app bundle (`Contents/Resources/Models`, populated at build
/// time by `scripts/fetch-model.sh` + `scripts/make-app.sh`), or — when that folder isn't
/// there, e.g. running from `swift run`/the smoke CLI outside `Qreata.app` — WhisperKit's
/// own lazy HubApi download into `base`.
public enum ModelLocation: Equatable {
    /// `modelFolder` is the CoreML model directory (`*.mlmodelc` + `config.json`);
    /// `tokenizerFolder` is the tokenizer directory (`tokenizer.json` + `config.json`).
    case bundled(modelFolder: URL, tokenizerFolder: URL)
    /// `base` is the root WhisperKit's `HubApi`-based downloader populates on first use
    /// and reuses on every later run.
    case download(base: URL)
}

/// Pure resolution logic, kept separate from `WhisperKitEngineLive` so it's unit-testable
/// without touching WhisperKit/CoreML at all.
public enum ModelLocationResolver {
    /// Layout expected under a bundled resources root (mirrors the two source trees
    /// `scripts/fetch-model.sh` populates in `Vendor/Models/`).
    static func modelSubpath(model: String) -> String {
        "whisperkit-coreml/openai_whisper-\(model)"
    }

    static func tokenizerSubpath(model: String) -> String {
        "tokenizer/openai/whisper-\(model)"
    }

    /// Resolves `.bundled` only when `bundledFolder` is non-nil and both the model and
    /// tokenizer subdirectories actually exist under it; otherwise falls back to
    /// `.download(base: downloadBase)`.
    public static func resolve(bundledFolder: URL?, model: String, downloadBase: URL,
                                fileManager: FileManager = .default) -> ModelLocation {
        guard let bundledFolder else { return .download(base: downloadBase) }

        let modelFolder = bundledFolder.appendingPathComponent(modelSubpath(model: model), isDirectory: true)
        let tokenizerFolder = bundledFolder.appendingPathComponent(tokenizerSubpath(model: model), isDirectory: true)

        guard isDirectory(modelFolder, fileManager: fileManager),
              isDirectory(tokenizerFolder, fileManager: fileManager) else {
            return .download(base: downloadBase)
        }
        return .bundled(modelFolder: modelFolder, tokenizerFolder: tokenizerFolder)
    }

    private static func isDirectory(_ url: URL, fileManager: FileManager) -> Bool {
        var isDir: ObjCBool = false
        let exists = fileManager.fileExists(atPath: url.path, isDirectory: &isDir)
        return exists && isDir.boolValue
    }
}
