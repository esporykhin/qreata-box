import AVFoundation
import CoreImage
import XCTest
import SwiftUI
import EditModel
import Recorder
import RenderEngine
@testable import QreataApp

/// Proves the "Скругление" (`videoBorderRadius`) fix by rendering the real
/// `PreviewPlayerView` offscreen (`ImageRenderer`) at radius 0 vs a near-max value and
/// diffing corner pixels — this is view wiring (an `AVPlayerLayer` hosted via
/// `NSViewRepresentable`), not mappable pure logic, so a pixel proof stands in for a
/// unit test (`LayoutMathTests` already covers the pure corner-radius formula itself).
/// Uses a tiny synthetic solid-color video written with `AVAssetWriter` so the test has
/// no dependency on any real recording being present on the machine.
@MainActor
final class PreviewRadiusSnapshotTests: XCTestCase {
    private var projectDir: URL!

    override func setUpWithError() throws {
        projectDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qreata-radius-snapshot-\(UUID().uuidString)/Rec.qreataproj")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: projectDir.deletingLastPathComponent())
    }

    /// Renders the video layer at `videoBorderRadius` 0 (sharp) vs 46 (near-max, out of
    /// the panel's 0...48 slider range) and asserts the top-left corner pixel — square
    /// inside the video rect, which a sharp corner fills opaque and a rounded corner
    /// leaves showing the background behind it — actually differs between the two. This
    /// is the exact regression the user reported: the slider moved but corners stayed
    /// square.
    func testCornerPixelDiffersBetweenSharpAndRoundedRadius() async throws {
        let width = 320
        let height = 200
        let manifest = ProjectManifest.standard(duration: 2, width: width, height: height, fps: 30,
                                                 hasCamera: false, hasMic: false, hasCursor: false,
                                                 now: "2026-08-12T10:00:00.000Z")
        let store = ProjectStore()
        try store.create(at: projectDir, manifest: manifest)
        let screenURL = try Self.writeSolidColorVideo(width: width, height: height,
                                                        color: CIColor(red: 1, green: 0.8, blue: 0, alpha: 1),
                                                        to: projectDir.appendingPathComponent("screen.mp4"))

        let vm = try EditorViewModel(projectURL: projectDir, store: store)
        let player = PlayerController(viewModel: vm, screenURL: screenURL, cameraURL: nil,
                                       screenStartHostTime: nil, cameraStartHostTime: nil)
        vm.playheadEdited = 0.5

        // Padding leaves a visible gap between the video and the frame edge, against a
        // background color distinct from the video's own color — the corner pixel right
        // at the video rect's own boundary is what a rounded vs. sharp clip disagrees on.
        vm.setPadding(20)

        vm.setRadius(0)
        let sharpImage = try renderCornerRegion(vm: vm, player: player, manifestWidth: width, manifestHeight: height)

        vm.setRadius(46)
        let roundedImage = try renderCornerRegion(vm: vm, player: player, manifestWidth: width, manifestHeight: height)

        let layout = LayoutMath.frameLayout(atSource: vm.playheadSource, state: vm.state,
                                             outputWidth: width, outputHeight: height)
        XCTAssertGreaterThan(layout.cornerRadius, 5, "test fixture should exercise a clearly-visible radius")

        // Sample 1pt inside the video rect's own top-left corner — close enough to the
        // corner that a radius=46 clip (~9.6pt here) cuts it away entirely (distance from
        // the rounded corner's circle center, computed below, exceeds its radius), while
        // a radius=0 clip leaves it untouched: sharp clip => the video's own color;
        // rounded clip => clipped away, background color shows through instead.
        let sampleX = Int(layout.videoRect.minX) + 1
        let sampleY = Int(layout.videoRect.minY) + 1
        let sharpPixel = pixel(sharpImage, x: sampleX, y: sampleY)
        let roundedPixel = pixel(roundedImage, x: sampleX, y: sampleY)

        XCTAssertNotEqual(sharpPixel, roundedPixel,
                           "radius=46 must visibly clip the video's corner relative to radius=0 " +
                           "(sharp=\(sharpPixel), rounded=\(roundedPixel)) — this is the " +
                           "\"Скругление\" preview regression")
    }

    // MARK: - Helpers

    private func renderCornerRegion(vm: EditorViewModel, player: PlayerController,
                                     manifestWidth: Int, manifestHeight: Int) throws -> CGImage {
        let view = PreviewPlayerView(viewModel: vm, player: player)
            .frame(width: CGFloat(manifestWidth), height: CGFloat(manifestHeight))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        guard let cgImage = renderer.cgImage else {
            throw XCTSkip("ImageRenderer produced no image (headless CI without a display?)")
        }
        return cgImage
    }

    private func pixel(_ image: CGImage, x: Int, y: Int) -> [UInt8] {
        guard let data = image.dataProvider?.data as Data?, x >= 0, y >= 0, x < image.width, y < image.height else {
            return []
        }
        let bytesPerPixel = image.bitsPerPixel / 8
        let offset = y * image.bytesPerRow + x * bytesPerPixel
        guard offset + bytesPerPixel <= data.count else { return [] }
        return Array(data[offset..<(offset + bytesPerPixel)])
    }

    /// Writes a `frames`-frame, single-color H.264 mp4 — just enough for `AVPlayer` to
    /// have a decodable frame at any seek position the test needs.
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
            throw NSError(domain: "PreviewRadiusSnapshotTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "no pixel buffer pool"])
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
