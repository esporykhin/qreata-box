import AppKit
import SwiftUI
import XCTest
@testable import QreataApp

/// Presses the floating toolbar's real buttons through AppKit event dispatch, in a panel
/// that is not key while another panel is — the situation during a recording.
@MainActor
final class RecordingToolbarInteractionTests: XCTestCase {
    private func makePanel(_ controller: RecordingToolsController) -> (NSPanel, NSView) {
        let hosting = FirstMouseHostingView(rootView: RecordingToolbarView(controller: controller))
        let size = hosting.fittingSize
        let panel = NSPanel(contentRect: CGRect(x: 200, y: 200, width: size.width, height: size.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = hosting
        hosting.frame = CGRect(origin: .zero, size: size)
        panel.orderFrontRegardless()
        hosting.layoutSubtreeIfNeeded()
        return (panel, hosting)
    }

    private func click(_ panel: NSPanel, at point: CGPoint) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: panel.windowNumber, context: nil, eventNumber: 0,
                                           clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
            panel.sendEvent(event)
        }
    }

    func testStopAndClearButtonsActOnFirstClickWhileAnotherPanelIsKey() async throws {
        let controller = RecordingToolsController()
        var stops = 0
        controller.onStop = { stops += 1 }
        controller.store.begin(.pen, color: RecordingToolColor.palette[0], at: CGPoint(x: 10, y: 10))
        controller.store.extend(to: CGPoint(x: 40, y: 10))
        controller.store.finish()
        controller.elementCount = 0 // refreshes toolbar state

        let key = KeyPanel(contentRect: CGRect(x: 0, y: 0, width: 50, height: 50),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        key.isReleasedWhenClosed = false
        key.orderFrontRegardless(); key.makeKey()
        defer { key.close() }

        let (panel, hosting) = makePanel(controller)
        defer { panel.close() }
        try await Task.sleep(for: .milliseconds(300))
        let midY = hosting.bounds.height - 8 - 22
        // Stop is the last control: 8 outer padding + 10 bar padding + 14 half-width.
        click(panel, at: CGPoint(x: hosting.bounds.width - 8 - 10 - 14, y: midY))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(stops, 1)

        XCTAssertFalse(controller.store.isEmpty)
        // Trash: stop (28) + divider (~5) + spacing; walk left until the store empties.
        var x = hosting.bounds.width - 8 - 10 - 28 - 6
        while !controller.store.isEmpty, x > hosting.bounds.width - 140 {
            click(panel, at: CGPoint(x: x, y: midY)); x -= 6
            try await Task.sleep(for: .milliseconds(30))
        }
        XCTAssertTrue(controller.store.isEmpty, "Clear must be reachable without entering drawing mode")
        XCTAssertEqual(stops, 1)
        controller.endSession()
    }

    func testDrawingModeLifecycleLeavesNothingBehind() {
        let controller = RecordingToolsController()
        controller.activate(.pen)
        XCTAssertEqual(controller.activeTool, .pen)
        controller.toggle(.pen)
        XCTAssertNil(controller.activeTool)
        controller.activate(.marker)
        controller.endSession()
        XCTAssertNil(controller.activeTool)
        XCTAssertFalse(controller.hasMarks)
        XCTAssertEqual(NSApp.windows.filter { $0.isVisible && $0.level.rawValue == NSWindow.Level.floating.rawValue - 1 }.count, 0)
    }
}

private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}
