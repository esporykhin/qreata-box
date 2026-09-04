import AVFoundation
import CoreImage
import ImageIO
import XCTest
import SwiftUI
import EditModel
import Recorder
import RenderEngine
@testable import QreataApp

/// Throwaway visual self-check for the app-wide flat light theme pass — renders
/// `LibraryScreenView` (with fake entries) and `EditorWindowView` offscreen via
/// `ImageRenderer` and writes PNGs to `/tmp/qreata-theme-smoke/` for manual inspection.
/// Write-only: asserts nothing about pixel content (unlike `PreviewRadiusSnapshotTests`,
/// which diffs specific pixels for a real regression). Safe to delete once the theme has
/// been eyeballed and signed off.
@MainActor
final class ThemeSmokeSnapshotTests: XCTestCase {
    private static let outputDir = URL(fileURLWithPath: "/tmp/qreata-theme-smoke")

    override class func setUp() {
        try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
    }

    func testRenderLibraryScreenSmoke() throws {
        if let liveDirectory = ProcessInfo.processInfo.environment["QREATA_LIBRARY_SMOKE_DIR"] {
            let view = LibraryScreenView(directoryProvider: { URL(fileURLWithPath: liveDirectory) },
                                         refreshToken: 0, onOpen: { _ in }, onRecordNew: {})
                .frame(width: 820, height: 760)
            try render(view, to: "library.png")
            return
        }
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qreata-theme-smoke-library-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Fake `.qreataproj` folders — no `project.json`, so entries fall back to their
        // date-derived title; that's fine, this is a visual smoke test, not a library
        // logic test.
        for name in ["20260101-090000.qreataproj", "20260102-140000.qreataproj", "20260103-183000.qreataproj"] {
            try FileManager.default.createDirectory(at: tempDir.appendingPathComponent(name),
                                                      withIntermediateDirectories: true)
        }

        let view = LibraryScreenView(directoryProvider: { tempDir }, refreshToken: 0,
                                      onOpen: { _ in }, onRecordNew: {})
            .frame(width: 1000, height: 640)
        try render(view, to: "library.png")
    }

    func testRenderEditorShellSmoke() async throws {
        let width = 640
        let height = 360
        let projectDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qreata-theme-smoke-editor-\(UUID().uuidString)/Rec.qreataproj")
        defer { try? FileManager.default.removeItem(at: projectDir.deletingLastPathComponent()) }

        let manifest = ProjectManifest.standard(duration: 4, width: width, height: height, fps: 30,
                                                 hasCamera: false, hasMic: false, hasCursor: false,
                                                 now: "2026-08-20T10:00:00.000Z")
        let store = ProjectStore()
        try store.create(at: projectDir, manifest: manifest)
        let screenURL = try Self.writeSolidColorVideo(width: width, height: height,
                                                        color: CIColor(red: 0.2, green: 0.4, blue: 0.9, alpha: 1),
                                                        to: projectDir.appendingPathComponent("screen.mp4"))

        let vm = try EditorViewModel(projectURL: projectDir, store: store)
        let player = PlayerController(viewModel: vm, screenURL: screenURL, cameraURL: nil,
                                       screenStartHostTime: nil, cameraStartHostTime: nil)
        vm.playheadEdited = 1.0

        let driveController = GoogleDriveController(clientIDProvider: { nil }, transport: URLSessionTransport(),
                                                     tokens: KeychainTokenStore(), openURL: { _ in })
        let model = MainWindowModel()
        let view = EditorWindowView(model: model, viewModel: vm, player: player, driveController: driveController)
            .frame(width: 1280, height: 800)
        try render(view, to: "editor.png")
    }

    /// Task-2 shell self-check: same synthetic project as `testRenderEditorShellSmoke`,
    /// but with a camera+cursor+mic project (every left-rail tool available) and a tool
    /// pre-selected, so the render actually exercises `EditorToolRail` + the contextual
    /// panel + `ScriptPanelView`, not just the preview/transport/timeline that the
    /// no-tracks project alone would show.
    func testRenderEditorShellNewSmoke() async throws {
        let width = 640
        let height = 360
        let projectDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qreata-shell-smoke-editor-\(UUID().uuidString)/Rec.qreataproj")
        defer { try? FileManager.default.removeItem(at: projectDir.deletingLastPathComponent()) }

        let manifest = ProjectManifest.standard(duration: 4, width: width, height: height, fps: 30,
                                                 hasCamera: true, hasMic: true, hasCursor: true,
                                                 now: "2026-08-20T10:00:00.000Z")
        let store = ProjectStore()
        try store.create(at: projectDir, manifest: manifest)
        let screenURL = try Self.writeSolidColorVideo(width: width, height: height,
                                                        color: CIColor(red: 0.2, green: 0.4, blue: 0.9, alpha: 1),
                                                        to: projectDir.appendingPathComponent("screen.mp4"))

        let vm = try EditorViewModel(projectURL: projectDir, store: store)
        let player = PlayerController(viewModel: vm, screenURL: screenURL, cameraURL: nil,
                                       screenStartHostTime: nil, cameraStartHostTime: nil)
        vm.playheadEdited = 1.0

        let driveController = GoogleDriveController(clientIDProvider: { nil }, transport: URLSessionTransport(),
                                                     tokens: KeychainTokenStore(), openURL: { _ in })
        let model = MainWindowModel()
        let view = EditorWindowView(model: model, viewModel: vm, player: player, driveController: driveController)
            .frame(width: 1280, height: 800)
        try render(view, to: "editor-shell.png")
    }

    /// Bug-fix verification for the editor-overflow report: renders the editor with the
    /// «Макет» contextual panel requested at compact, regular, and wide window sizes.
    /// The responsive shell hides the script panel where it cannot coexist with a usable
    /// preview and swaps in the compact transport row. Manual/
    /// eyeball check only, same as the other smoke tests in this file.
    func testRenderEditorShellBothPanelsOpenAtMinAndWideSizes() async throws {
        let width = 640
        let height = 360
        let projectDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qreata-panels-smoke-editor-\(UUID().uuidString)/Rec.qreataproj")
        defer { try? FileManager.default.removeItem(at: projectDir.deletingLastPathComponent()) }

        let manifest = ProjectManifest.standard(duration: 4, width: width, height: height, fps: 30,
                                                 hasCamera: true, hasMic: true, hasCursor: true,
                                                 now: "2026-08-21T10:00:00.000Z")
        let store = ProjectStore()
        try store.create(at: projectDir, manifest: manifest)
        let screenURL = try Self.writeSolidColorVideo(width: width, height: height,
                                                        color: CIColor(red: 0.2, green: 0.4, blue: 0.9, alpha: 1),
                                                        to: projectDir.appendingPathComponent("screen.mp4"))

        for (label, size) in [
            ("compact", CGSize(width: 900, height: 600)),
            ("regular", CGSize(width: 1_100, height: 700)),
            ("wide", CGSize(width: 1_400, height: 800))
        ] {
            let vm = try EditorViewModel(projectURL: projectDir, store: store)
            let player = PlayerController(viewModel: vm, screenURL: screenURL, cameraURL: nil,
                                           screenStartHostTime: nil, cameraStartHostTime: nil)
            vm.playheadEdited = 1.0
            let driveController = GoogleDriveController(clientIDProvider: { nil }, transport: URLSessionTransport(),
                                                         tokens: KeychainTokenStore(), openURL: { _ in })
            let model = MainWindowModel()
            let view = EditorWindowView(model: model, viewModel: vm, player: player, driveController: driveController,
                                        initialTool: .layout)
                .frame(width: size.width, height: size.height)
            try render(view, to: "editor-both-panels-\(label).png")
        }
    }

    // MARK: - Helpers

    private func render(_ view: some View, to filename: String) throws {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        guard let cgImage = renderer.cgImage else {
            throw XCTSkip("ImageRenderer produced no image (headless CI without a display?)")
        }
        let url = Self.outputDir.appendingPathComponent(filename)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
            throw XCTSkip("Could not create PNG destination")
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        CGImageDestinationFinalize(destination)
    }

    private static func writeSolidColorVideo(width: Int, height: Int, color: CIColor, to url: URL,
                                              frames: Int = 30, fps: Int32 = 30) throws -> URL {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attributes)
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let ciContext = CIContext()
        let image = CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
        guard let pool = adaptor.pixelBufferPool else {
            throw NSError(domain: "ThemeSmokeSnapshotTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "no pixel buffer pool"])
        }
        for frame in 0..<frames {
            var pixelBufferOut: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBufferOut)
            guard let pixelBuffer = pixelBufferOut else { continue }
            ciContext.render(image, to: pixelBuffer)
            while !input.isReadyForMoreMediaData {
                usleep(1_000)
            }
            let time = CMTime(value: CMTimeValue(frame), timescale: fps)
            adaptor.append(pixelBuffer, withPresentationTime: time)
        }
        input.markAsFinished()
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting { semaphore.signal() }
        semaphore.wait()
        return url
    }
}
