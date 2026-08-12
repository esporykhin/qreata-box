import CoreGraphics
import XCTest
@testable import QreataApp

final class LauncherWindowPlacementTests: XCTestCase {
    private let mainScreen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    private let defaultRect = CGRect(x: 1576, y: 480, width: 320, height: 560)

    func test_resolve_whenNoSavedFrame_returnsDefault() {
        let resolved = LauncherWindowPlacement.resolve(saved: nil, screens: [mainScreen], defaultFor: defaultRect)

        XCTAssertEqual(resolved, defaultRect)
    }

    func test_resolve_whenSavedFullyOnScreen_returnsSavedUnchanged() {
        let saved = CGRect(x: 100, y: 100, width: 320, height: 560)

        let resolved = LauncherWindowPlacement.resolve(saved: saved, screens: [mainScreen], defaultFor: defaultRect)

        XCTAssertEqual(resolved, saved)
    }

    func test_resolve_whenSavedFullyOffEveryScreen_returnsDefault() {
        // A leftover position from a since-disconnected second display, entirely outside
        // the one screen that's currently connected.
        let saved = CGRect(x: 5000, y: 5000, width: 320, height: 560)

        let resolved = LauncherWindowPlacement.resolve(saved: saved, screens: [mainScreen], defaultFor: defaultRect)

        XCTAssertEqual(resolved, defaultRect)
    }

    func test_resolve_whenSavedOverlapsBelowMinimumThreshold_returnsDefault() {
        // Only a 10x10 sliver hangs onto the screen — below the 80x40 minimum overlap, so
        // this should NOT be trusted as "reachable".
        let saved = CGRect(x: mainScreen.maxX - 10, y: mainScreen.maxY - 10, width: 320, height: 560)

        let resolved = LauncherWindowPlacement.resolve(saved: saved, screens: [mainScreen], defaultFor: defaultRect)

        XCTAssertEqual(resolved, defaultRect)
    }

    func test_resolve_whenSavedPartiallyOffRightEdge_clampsInsideScreen() {
        let saved = CGRect(x: mainScreen.maxX - 100, y: 200, width: 320, height: 560)

        let resolved = LauncherWindowPlacement.resolve(saved: saved, screens: [mainScreen], defaultFor: defaultRect)

        XCTAssertEqual(resolved.size, saved.size)
        XCTAssertEqual(resolved.maxX, mainScreen.maxX)
        XCTAssertEqual(resolved.minY, saved.minY)
        XCTAssertTrue(mainScreen.contains(resolved))
    }

    func test_resolve_whenSavedPartiallyOffBottomLeftEdge_clampsInsideScreen() {
        let saved = CGRect(x: -100, y: -200, width: 320, height: 560)

        let resolved = LauncherWindowPlacement.resolve(saved: saved, screens: [mainScreen], defaultFor: defaultRect)

        XCTAssertEqual(resolved.size, saved.size)
        XCTAssertEqual(resolved.minX, mainScreen.minX)
        XCTAssertEqual(resolved.minY, mainScreen.minY)
        XCTAssertTrue(mainScreen.contains(resolved))
    }

    func test_resolve_whenSavedLargerThanScreen_pinsToScreenOrigin() {
        let tinyScreen = CGRect(x: 0, y: 0, width: 200, height: 200)
        let saved = CGRect(x: -50, y: -50, width: 320, height: 560)

        let resolved = LauncherWindowPlacement.resolve(saved: saved, screens: [tinyScreen], defaultFor: defaultRect)

        XCTAssertEqual(resolved.origin, tinyScreen.origin)
    }

    /// A saved frame taller than the current screen (e.g. left over from a pre-redesign
    /// build with a much taller panel, or a screen swap to something shorter) must not just
    /// have its origin pinned while still overhanging the bottom — the HEIGHT itself has to
    /// shrink to fit, so the resolved rect is always fully containable within the screen.
    func test_resolve_whenSavedTallerThanScreen_clampsHeightAndPushesOriginInside() {
        let shortScreen = CGRect(x: 0, y: 0, width: 1920, height: 700)
        let saved = CGRect(x: 100, y: 50, width: 320, height: 900)

        let resolved = LauncherWindowPlacement.resolve(saved: saved, screens: [shortScreen], defaultFor: defaultRect)

        XCTAssertEqual(resolved.width, saved.width)
        XCTAssertEqual(resolved.height, shortScreen.height)
        XCTAssertEqual(resolved.minY, shortScreen.minY)
        XCTAssertTrue(shortScreen.contains(resolved))
    }

    /// Same guard, but for a saved frame that's both taller AND wider than the current
    /// screen — both axes must clamp independently.
    func test_resolve_whenSavedWiderAndTallerThanScreen_clampsBothAxes() {
        let smallScreen = CGRect(x: 0, y: 0, width: 250, height: 300)
        let saved = CGRect(x: -20, y: -20, width: 320, height: 560)

        let resolved = LauncherWindowPlacement.resolve(saved: saved, screens: [smallScreen], defaultFor: defaultRect)

        XCTAssertEqual(resolved, smallScreen)
    }

    func test_resolve_withMultipleScreens_usesTheOneSavedRectOverlaps() {
        let secondScreen = CGRect(x: 1920, y: 0, width: 1920, height: 1080)
        let saved = CGRect(x: 1920 + 100, y: 100, width: 320, height: 560)

        let resolved = LauncherWindowPlacement.resolve(saved: saved,
                                                        screens: [mainScreen, secondScreen],
                                                        defaultFor: defaultRect)

        XCTAssertEqual(resolved, saved)
    }
}
