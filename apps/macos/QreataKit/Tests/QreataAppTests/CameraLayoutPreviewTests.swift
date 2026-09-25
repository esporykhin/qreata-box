import AppKit
import AVFoundation
import ScreenCaptureKit
import SwiftUI
import XCTest
import EditModel
import Recorder
@testable import QreataApp

@MainActor
final class CameraLayoutPreviewTests: XCTestCase {
    func testNativeVideoClipStaysFixedDuringZoom() {
        let view = PlayerLayerHostView(frame: NSRect(x: 0, y: 0, width: 640, height: 400))
        view.videoCornerRadius = 32
        view.zoomScale = 2
        view.zoomOffset = CGPoint(x: -50, y: 20)
        view.layout()
        XCTAssertEqual(view.layer?.cornerRadius, 32)
        XCTAssertEqual(view.layer?.masksToBounds, true)
        XCTAssertEqual(view.playerLayer.frame.size, CGSize(width: 1280, height: 800))
        XCTAssertEqual(view.playerLayer.frame.midX, 270)
        XCTAssertEqual(view.playerLayer.frame.midY, 180)
    }

    /// Opt-in capture of real decoded video; SwiftUI ImageRenderer omits AVPlayerLayer.
    func testCaptureLiveLayouts() async throws {
        guard let path = ProcessInfo.processInfo.environment["QREATA_LAYOUT_QA_PROJECT"],
              let output = ProcessInfo.processInfo.environment["QREATA_LAYOUT_QA_OUTPUT"] else {
            throw XCTSkip("Set layout QA fixture and output paths to capture live video")
        }
        let project = URL(fileURLWithPath: path)
        let vm = try EditorViewModel(projectURL: project, store: ProjectStore())
        let player = PlayerController(viewModel: vm,
            screenURL: project.appendingPathComponent("screen-chunk-0001.mp4"),
            cameraURL: project.appendingPathComponent("camera-chunk-0001.mp4"),
            screenStartHostTime: nil, cameraStartHostTime: nil)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 625),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = NSHostingView(rootView: HStack(spacing: 0) {
            VStack { CameraLayoutSection(viewModel: vm); VideoSection(viewModel: vm); Spacer() }
                .padding(12).frame(width: 320).background(Color.white)
            PreviewPlayerView(viewModel: vm, player: player).frame(width: 880, height: 550)
        }.frame(width: 1200, height: 625).background(Color.gray.opacity(0.1)))
        window.orderBack(nil)
        defer { player.pause(); window.close() }
        player.seek(toEdited: 0.5)
        try await Task.sleep(for: .seconds(1))
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        let target = try XCTUnwrap(content.windows.first { $0.windowID == CGWindowID(window.windowNumber) })
        let filter = SCContentFilter(desktopIndependentWindow: target)
        let config = SCStreamConfiguration()
        config.width = 1200; config.height = 625; config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        for layout in CameraLayout.allCases {
            var camera = try XCTUnwrap(vm.state.cameraLayer)
            camera.layout = layout; camera.shape = .rounded; camera.aspectRatio = 0.625; camera.size = 35
            vm.setCameraLayer(camera)
            try await Task.sleep(for: .milliseconds(700))
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            let bitmap = NSBitmapImageRep(cgImage: image)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: output).appendingPathComponent("preview-\(layout.rawValue).png"))
        }
    }
}
