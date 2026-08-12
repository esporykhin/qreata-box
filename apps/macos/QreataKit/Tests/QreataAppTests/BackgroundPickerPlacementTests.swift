import XCTest
@testable import QreataApp

final class BackgroundPickerPlacementTests: XCTestCase {
    /// A generous 1920x1080-ish visible screen, origin at (0,0) — AppKit screen coords.
    let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    let pickerSize = CGSize(width: 224, height: 260)

    // MARK: - Preferred side: above

    func testPrefersAboveWhenRoomExists() {
        // Bubble resting bottom-right but with enough room left of it that anchoring the
        // (wider) picker at the bubble's own left edge doesn't need clamping — isolates
        // "prefers above" from the separate horizontal-clamp behavior below.
        let bubble = CGRect(x: 1400, y: 24, width: 180, height: 220)
        let origin = BackgroundPickerPlacement.origin(bubbleFrame: bubble, pickerSize: pickerSize, screenVisibleFrame: screen)

        XCTAssertEqual(origin.y, bubble.maxY + BackgroundPickerPlacement.gap)
        XCTAssertEqual(origin.x, bubble.minX)
    }

    func testHorizontallyClampsToStayOnScreenWhenAbove() {
        // Bubble hugging the right edge — picker anchored at bubble.minX would still fit
        // here since bubble.minX (1700) + pickerSize.width (224) = 1924 > 1920, so it
        // must clamp leftward.
        let bubble = CGRect(x: 1750, y: 24, width: 180, height: 220)
        let origin = BackgroundPickerPlacement.origin(bubbleFrame: bubble, pickerSize: pickerSize, screenVisibleFrame: screen)

        XCTAssertEqual(origin.x, screen.maxX - pickerSize.width - BackgroundPickerPlacement.edgeInset)
        XCTAssertLessThanOrEqual(origin.x + pickerSize.width, screen.maxX)
    }

    // MARK: - Falls back to below when above has no room

    func testFallsBackToBelowWhenBubbleNearTopEdge() {
        // Bubble dragged to the very top of the screen — no room above it.
        let bubble = CGRect(x: 800, y: 900, width: 180, height: 220)
        let origin = BackgroundPickerPlacement.origin(bubbleFrame: bubble, pickerSize: pickerSize, screenVisibleFrame: screen)

        XCTAssertEqual(origin.y, bubble.minY - BackgroundPickerPlacement.gap - pickerSize.height)
        XCTAssertGreaterThanOrEqual(origin.y, screen.minY)
    }

    // MARK: - Falls back to left/right when neither above nor below fit

    func testFallsBackToLeftWhenNeitherAboveNorBelowFitAndLeftHasRoom() {
        // A very short screen so neither above nor below the bubble has room, and the
        // bubble sits at the right edge so "left" is the side with space.
        let shortScreen = CGRect(x: 0, y: 0, width: 1920, height: 240)
        let bubble = CGRect(x: 1700, y: 0, width: 180, height: 240)
        let origin = BackgroundPickerPlacement.origin(bubbleFrame: bubble, pickerSize: pickerSize, screenVisibleFrame: shortScreen)

        XCTAssertEqual(origin.x, bubble.minX - BackgroundPickerPlacement.gap - pickerSize.width)
    }

    func testFallsBackToRightWhenOnlyRightHasRoom() {
        let shortScreen = CGRect(x: 0, y: 0, width: 1920, height: 240)
        let bubble = CGRect(x: 0, y: 0, width: 180, height: 240)
        let origin = BackgroundPickerPlacement.origin(bubbleFrame: bubble, pickerSize: pickerSize, screenVisibleFrame: shortScreen)

        XCTAssertEqual(origin.x, bubble.maxX + BackgroundPickerPlacement.gap)
    }

    // MARK: - Degenerate: picker bigger than the screen

    func testClampsWithoutCrashingWhenPickerLargerThanScreen() {
        let tinyScreen = CGRect(x: 0, y: 0, width: 100, height: 100)
        let bubble = CGRect(x: 0, y: 0, width: 90, height: 90)
        let origin = BackgroundPickerPlacement.origin(bubbleFrame: bubble, pickerSize: pickerSize, screenVisibleFrame: tinyScreen)

        // Pinned to the low edge inset rather than a negative/garbage coordinate.
        XCTAssertEqual(origin.x, tinyScreen.minX + BackgroundPickerPlacement.edgeInset)
        XCTAssertEqual(origin.y, tinyScreen.minY + BackgroundPickerPlacement.edgeInset)
    }

    // MARK: - Multi-monitor: negative-origin screen

    func testHandlesNegativeOriginSecondaryScreen() {
        // A secondary display positioned to the left of the main one in AppKit's global
        // coordinate space has negative-origin screen coordinates.
        let secondaryScreen = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let bubble = CGRect(x: -220, y: 24, width: 180, height: 220)
        let origin = BackgroundPickerPlacement.origin(bubbleFrame: bubble, pickerSize: pickerSize, screenVisibleFrame: secondaryScreen)

        XCTAssertEqual(origin.y, bubble.maxY + BackgroundPickerPlacement.gap)
        XCTAssertGreaterThanOrEqual(origin.x, secondaryScreen.minX)
        XCTAssertLessThanOrEqual(origin.x + pickerSize.width, secondaryScreen.maxX)
    }

    // MARK: - Always fully on-screen, exhaustively

    func testAlwaysFullyOnScreenAcrossBubblePositionsAroundTheEdges() {
        let positions: [CGPoint] = [
            CGPoint(x: 0, y: 0),
            CGPoint(x: 0, y: 1060),
            CGPoint(x: 1900, y: 0),
            CGPoint(x: 1900, y: 1060),
            CGPoint(x: 960, y: 0),
            CGPoint(x: 960, y: 1060),
            CGPoint(x: 0, y: 500),
            CGPoint(x: 1900, y: 500),
        ]
        for position in positions {
            let bubble = CGRect(origin: position, size: CGSize(width: 180, height: 220))
            let origin = BackgroundPickerPlacement.origin(bubbleFrame: bubble, pickerSize: pickerSize, screenVisibleFrame: screen)
            XCTAssertGreaterThanOrEqual(origin.x, screen.minX, "x too far left for bubble at \(position)")
            XCTAssertLessThanOrEqual(origin.x + pickerSize.width, screen.maxX, "x too far right for bubble at \(position)")
            XCTAssertGreaterThanOrEqual(origin.y, screen.minY, "y too far down for bubble at \(position)")
            XCTAssertLessThanOrEqual(origin.y + pickerSize.height, screen.maxY, "y too far up for bubble at \(position)")
        }
    }
}
