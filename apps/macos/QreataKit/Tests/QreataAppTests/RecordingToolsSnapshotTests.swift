import AppKit
import CoreImage
import MediaEffects
import SwiftUI
import XCTest
@testable import QreataApp

/// Renders the recording tools' surfaces for visual review (docs/ux). The frame test also
/// proves the whole burn-in path: store → snapshot → overlay → privacy processor.
@MainActor
final class RecordingToolsSnapshotTests: XCTestCase {
    private var output: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["QREATA_SNAPSHOT_DIR"] ?? "/tmp/qreata-ux-review")
    }

    private func write<V: View>(_ view: V, name: String) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let host = NSHostingView(rootView: view.padding(16).background(Color(hex: "#5B6472")))
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            .write(to: output.appendingPathComponent(name))
        XCTAssertGreaterThan(host.bounds.width, 100)
    }

    func testMenuAndToolbar() throws {
        let controller = RecordingToolsController()
        try write(RecordingToolsMenuView(controller: controller, elementCount: 2, onPickElements: {}, onSelect: { _ in }),
                  name: "tools-menu.png")
        try write(RecordingToolbarView(controller: controller), name: "tools-toolbar.png")
    }

    func testMarksAndBlurAreBurnedIntoTheFrame() throws {
        let store = RecordingToolsStore()
        let capture = CGRect(x: 0, y: 0, width: 640, height: 360)
        func drag(_ tool: RecordingTool, _ color: Int, _ points: [CGPoint]) {
            store.begin(tool, color: RecordingToolColor.palette[color], at: points[0])
            points.dropFirst().forEach(store.extend(to:))
            store.finish()
        }
        drag(.rectangle, 0, [CGPoint(x: 60, y: 60), CGPoint(x: 300, y: 150)])
        drag(.arrow, 3, [CGPoint(x: 520, y: 300), CGPoint(x: 330, y: 170)])
        drag(.marker, 1, [CGPoint(x: 80, y: 250), CGPoint(x: 180, y: 252), CGPoint(x: 300, y: 248)])
        drag(.pen, 2, (0...40).map { CGPoint(x: 360 + Double($0) * 5, y: 80 + sin(Double($0) / 4) * 25) })
        drag(.blurArea, 0, [CGPoint(x: 380, y: 220), CGPoint(x: 600, y: 330)])
        let snapshot = store.annotationSnapshot(in: capture)
        XCTAssertEqual(snapshot.annotations.count, 4)
        XCTAssertEqual(snapshot.blurRegions.count, 1)

        // A fake desktop: white page with dark "text" stripes.
        let size = CGSize(width: 1280, height: 720)
        var frame = CIImage(color: .white).cropped(to: CGRect(origin: .zero, size: size))
        for row in 0..<20 {
            frame = CIImage(color: CIColor(red: 0.15, green: 0.17, blue: 0.2))
                .cropped(to: CGRect(x: 80, y: 40 + row * 34, width: 1120 - (row % 3) * 160, height: 12))
                .composited(over: frame)
        }
        let redacted = PrivacyRenderer.image(frame, regions: snapshot.blurRegions, at: 0)
        let overlay = try XCTUnwrap(AnnotationRenderer.overlay(snapshot.annotations, size: size))
        let result = overlay.composited(over: redacted).cropped(to: frame.extent)
        let context = CIContext()
        let image = try XCTUnwrap(context.createCGImage(result, from: frame.extent))
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            .write(to: output.appendingPathComponent("tools-burned-frame.png"))

        func pixel(_ x: Int, _ y: Int) -> [UInt8] {
            var data = [UInt8](repeating: 0, count: 4)
            context.render(result, toBitmap: &data, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1),
                           format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            return Array(data.prefix(3))
        }
        // Rectangle's top edge (screen y 60 → pixel row 720 − 120) is the accent red.
        let edge = pixel(360, 600)
        XCTAssertGreaterThan(edge[0], 200); XCTAssertLessThan(edge[1], 110)
        // Inside the blur area a stripe row is no longer crisp dark-on-white.
        let blurred = pixel(980, 720 - 550)
        XCTAssertGreaterThan(blurred[0], 60); XCTAssertLessThan(blurred[0], 250)
    }
}
