import XCTest
@testable import Transcription

final class ModelLocationTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModelLocationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private var downloadBase: URL {
        tempDir.appendingPathComponent("download-base", isDirectory: true)
    }

    func makeBundledFolders(model: String = "base") throws -> URL {
        let root = tempDir.appendingPathComponent("Resources/Models", isDirectory: true)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("whisperkit-coreml/openai_whisper-\(model)", isDirectory: true),
            withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("tokenizer/openai/whisper-\(model)", isDirectory: true),
            withIntermediateDirectories: true)
        return root
    }

    func test_resolve_returnsBundled_whenBothSubfoldersExist() throws {
        let root = try makeBundledFolders()

        let location = ModelLocationResolver.resolve(bundledFolder: root, model: "base", downloadBase: downloadBase)

        guard case .bundled(let modelFolder, let tokenizerFolder) = location else {
            return XCTFail("expected .bundled, got \(location)")
        }
        XCTAssertEqual(modelFolder, root.appendingPathComponent("whisperkit-coreml/openai_whisper-base", isDirectory: true))
        XCTAssertEqual(tokenizerFolder, root.appendingPathComponent("tokenizer/openai/whisper-base", isDirectory: true))
    }

    func test_resolve_fallsBackToDownload_whenBundledFolderIsNil() {
        let location = ModelLocationResolver.resolve(bundledFolder: nil, model: "base", downloadBase: downloadBase)

        XCTAssertEqual(location, .download(base: downloadBase))
    }

    func test_resolve_fallsBackToDownload_whenModelSubfolderMissing() throws {
        let root = tempDir.appendingPathComponent("Resources/Models", isDirectory: true)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("tokenizer/openai/whisper-base", isDirectory: true),
            withIntermediateDirectories: true)
        // No `whisperkit-coreml/openai_whisper-base` created.

        let location = ModelLocationResolver.resolve(bundledFolder: root, model: "base", downloadBase: downloadBase)

        XCTAssertEqual(location, .download(base: downloadBase))
    }

    func test_resolve_fallsBackToDownload_whenTokenizerSubfolderMissing() throws {
        let root = tempDir.appendingPathComponent("Resources/Models", isDirectory: true)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("whisperkit-coreml/openai_whisper-base", isDirectory: true),
            withIntermediateDirectories: true)
        // No tokenizer folder created.

        let location = ModelLocationResolver.resolve(bundledFolder: root, model: "base", downloadBase: downloadBase)

        XCTAssertEqual(location, .download(base: downloadBase))
    }

    func test_resolve_fallsBackToDownload_whenBundledFolderDoesNotExistAtAll() {
        let missing = tempDir.appendingPathComponent("does-not-exist", isDirectory: true)

        let location = ModelLocationResolver.resolve(bundledFolder: missing, model: "base", downloadBase: downloadBase)

        XCTAssertEqual(location, .download(base: downloadBase))
    }

    func test_resolve_fallsBackToDownload_whenBundledPathIsAFileNotADirectory() throws {
        let root = tempDir.appendingPathComponent("Resources/Models", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let modelPath = root.appendingPathComponent("whisperkit-coreml/openai_whisper-base")
        try FileManager.default.createDirectory(at: modelPath.deletingLastPathComponent(), withIntermediateDirectories: true)
        // A plain file where a directory is expected.
        try Data().write(to: modelPath)

        let location = ModelLocationResolver.resolve(bundledFolder: root, model: "base", downloadBase: downloadBase)

        XCTAssertEqual(location, .download(base: downloadBase))
    }

    func test_resolve_usesModelNameInSubpaths() throws {
        let root = try makeBundledFolders(model: "small")

        let location = ModelLocationResolver.resolve(bundledFolder: root, model: "small", downloadBase: downloadBase)

        guard case .bundled(let modelFolder, let tokenizerFolder) = location else {
            return XCTFail("expected .bundled, got \(location)")
        }
        XCTAssertTrue(modelFolder.path.hasSuffix("openai_whisper-small"))
        XCTAssertTrue(tokenizerFolder.path.hasSuffix("whisper-small"))
    }
}
