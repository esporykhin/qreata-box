import AppKit
import SwiftUI
import XCTest
@testable import QreataApp

/// Host native controls in an actual view hierarchy: ImageRenderer substitutes
/// placeholder symbols for AppKit-backed fields, sliders, and cursor overlays.
@MainActor
final class LibraryUsabilitySnapshotTests: XCTestCase {
    func testLibraryAtCompactAndWideWidths() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("qreata-ux-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in ["20260901-090000", "20260902-140000", "20260903-180000"] {
            try FileManager.default.createDirectory(
                at: directory.appendingPathComponent(name + ".qreataproj"), withIntermediateDirectories: true)
        }
        let output = URL(fileURLWithPath: "/tmp/qreata-ux-review")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for width: CGFloat in [640, 1000] {
            let view = LibraryScreenView(directoryProvider: { directory }, refreshToken: 0,
                                         onOpen: { _ in }, onRecordNew: {})
            let host = NSHostingView(rootView: view)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 640),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.orderBack(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(600))
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: output.appendingPathComponent("library-\(Int(width)).png"))
        }
    }
}
