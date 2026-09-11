import AppKit
import AVFoundation
import ScreenCaptureKit
import SwiftUI
import XCTest
import EditModel
import Recorder
import RenderEngine
@testable import QreataApp

/// Opt-in production of demo footage from real application views and editing logic.
/// Uses disposable sample projects and never opens the user's recording library.
@MainActor
final class ProductDemoCaptureTests: XCTestCase {
    func testCaptureProductDemo() async throws {
        guard let path = ProcessInfo.processInfo.environment["QREATA_DEMO_OUTPUT"] else {
            throw XCTSkip("Set QREATA_DEMO_OUTPUT to render the product demo")
        }
        guard #available(macOS 15.0, *) else { throw XCTSkip("Demo recording requires macOS 15") }
        let previousLanguage = AppSettings().appLanguage
        AppSettings().appLanguage = .english
        defer { AppSettings().appLanguage = previousLanguage }
        let output = URL(fileURLWithPath: path)
        let assets = output.appendingPathComponent("captures")
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let project = output.appendingPathComponent("projects/20260901-120000.qreataproj")
        try ProjectStore().saveEditState(.initial(duration: 18, now: "2026-09-06T12:00:00Z"), to: project)
        let vm = try EditorViewModel(projectURL: project, store: ProjectStore())
        let player = PlayerController(viewModel: vm, screenURL: project.appendingPathComponent("screen.mp4"),
                                      cameraURL: nil, screenStartHostTime: nil, cameraStartHostTime: nil)
        let drive = GoogleDriveController(clientIDProvider: { nil }, transport: URLSessionTransport(),
                                         tokens: KeychainTokenStore(), openURL: { _ in })
        let model = MainWindowModel()
        model.go(to: .editor(project))
        let license = LicenseController()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 900),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.backgroundColor = .white
        defer { window.close() }
        func host(_ view: some View) {
            window.contentView = NSHostingView(rootView: view.frame(width: 1440, height: 900))
            window.orderBack(nil)
        }
        func editor(_ tool: EditorTool?) -> some View {
            VStack(spacing: 0) {
                MainTopBar(model: model, licenseController: license, showWordmark: false)
                EditorWindowView(model: model, viewModel: vm, player: player,
                                 driveController: drive, initialTool: tool)
            }
        }
        // ScreenCaptureKit captures the actual rendered window, including AVPlayerLayer.
        host(LibraryScreenView(directoryProvider: { output.appendingPathComponent("projects") },
                               refreshToken: 0, onOpen: { _ in }, onRecordNew: {}))
        try await Task.sleep(for: .seconds(1))
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        let target = try XCTUnwrap(content.windows.first { $0.windowID == CGWindowID(window.windowNumber) })
        let filter = SCContentFilter(desktopIndependentWindow: target)
        let config = SCStreamConfiguration()
        config.width = 1440
        config.height = 900
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        func frame(_ name: String) async throws {
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            let bitmap = NSBitmapImageRep(cgImage: image)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: assets.appendingPathComponent(name + ".png"))
        }
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        let recordingConfig = SCRecordingOutputConfiguration()
        recordingConfig.outputURL = output.appendingPathComponent("qreata-screencast.mp4")
        try? FileManager.default.removeItem(at: recordingConfig.outputURL)
        let delegate = DemoRecordingDelegate()
        let recording = SCRecordingOutput(configuration: recordingConfig, delegate: delegate)
        let stream = SCStream(filter: filter, configuration: config, delegate: nil)
        try stream.addRecordingOutput(recording)
        try await stream.startCapture()
        let start = Date()
        var chapters: [[String: Any]] = []
        func mark(_ name: String) { chapters.append(["name": name, "start": Date().timeIntervalSince(start)]) }
        mark("library")
        try await frame("01-library")
        try await Task.sleep(for: .seconds(5))
        mark("record")
        let recorder = RecorderViewModel(sessionFactory: { _ in throw NSError(domain: "Demo", code: 1) },
                                         projectDirectory: output.appendingPathComponent("projects"))
        recorder.cameraPreviewEnabled = false
        recorder.cameraEnabled = false
        recorder.micEnabled = false
        host(TellaLauncherView(viewModel: recorder, selfPreview: SelfPreviewController(), onClose: {}, onShowLibrary: {}))
        try await Task.sleep(for: .milliseconds(700))
        try await frame("00-record")
        try await Task.sleep(for: .seconds(5))
        mark("editor")
        host(editor(nil))
        player.seek(toEdited: 3)
        try await Task.sleep(for: .seconds(1))
        try await frame("02-editor")
        player.play()
        try await Task.sleep(for: .seconds(5))
        player.pause()
        mark("layout")
        host(editor(.layout))
        try await Task.sleep(for: .milliseconds(500))
        for i in 0..<24 {
            vm.setPadding(20 + Double(i) * 2)
            vm.setRadius(12 + Double(i))
            if i == 12 { vm.setBackground(BackgroundState(type: .solid, color: "#DDD6FE")) }
            try await Task.sleep(for: .milliseconds(200))
            try await frame(String(format: "03-layout-%03d", i))
        }
        try await Task.sleep(for: .seconds(2))
        mark("cut")
        host(editor(.cut))
        player.seek(toEdited: 6)
        vm.playheadEdited = 6
        vm.splitAtPlayhead()
        player.seek(toEdited: 12)
        vm.playheadEdited = 12
        vm.splitAtPlayhead()
        try await Task.sleep(for: .milliseconds(600))
        try await frame("04-cut")
        try await Task.sleep(for: .seconds(5))
        mark("zoom")
        host(editor(.zoom))
        vm.addZoomRegion(atSource: 4, x: 0.5, y: 0.4)
        player.seek(toEdited: 5)
        try await Task.sleep(for: .milliseconds(600))
        try await frame("05-zoom")
        try await Task.sleep(for: .seconds(5))
        try vm.saveIfNeeded()
        let export = ExportViewModel(editor: vm, exporter: Exporter(), savePanelProvider: {
            output.appendingPathComponent("qreata-sample-export.mp4")
        })
        host(ZStack {
            editor(nil)
            Color.black.opacity(0.18)
            ExportSheetView(viewModel: export, driveController: drive)
                .background(Theme.Light.surface)
                .clipShape(RoundedRectangle(cornerRadius: 20))
        })
        mark("export")
        await export.start()
        guard case .done = export.phase else { return XCTFail("Export did not complete: \(export.phase)") }
        host(ZStack {
            editor(nil)
            Color.black.opacity(0.18)
            ExportSheetView(viewModel: export, driveController: drive)
                .background(Theme.Light.surface)
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .shadow(radius: 25)
        })
        try await Task.sleep(for: .milliseconds(600))
        try await frame("06-export")
        try await Task.sleep(for: .seconds(5))
        mark("end")
        try await stream.stopCapture()
        for _ in 0..<50 {
            if delegate.finished || delegate.error != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertNil(delegate.error)
        XCTAssertTrue(delegate.finished)
        try JSONSerialization.data(withJSONObject: chapters, options: .prettyPrinted)
            .write(to: output.appendingPathComponent("chapters.json"))
    }
}

@available(macOS 15.0, *)
@MainActor
private final class DemoRecordingDelegate: NSObject, SCRecordingOutputDelegate {
    var finished = false
    var error: Error?
    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in self.finished = true }
    }
    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        Task { @MainActor in self.error = error }
    }
}
