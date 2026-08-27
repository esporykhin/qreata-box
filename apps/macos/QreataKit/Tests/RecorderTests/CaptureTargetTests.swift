import XCTest
@testable import Recorder

final class CaptureTargetTests: XCTestCase {
    private let catalog = CaptureSourceCatalog(
        displays: [
            CaptureDisplaySource(displayID: 1, widthInPoints: 1_728, heightInPoints: 1_117,
                                 backingScaleFactor: 2, displayName: "Built-in"),
            CaptureDisplaySource(displayID: 2, widthInPoints: 1_920, heightInPoints: 1_080,
                                 backingScaleFactor: 1, displayName: "External")
        ],
        windows: [
            CaptureWindowSource(windowID: 42, owningApplicationBundleIdentifier: "com.example.notes", title: "Notes"),
            CaptureWindowSource(windowID: 99, owningApplicationBundleIdentifier: "ru.qreata.studio", title: "Qreata")
        ],
        applications: [
            CaptureApplicationSource(bundleIdentifier: "com.example.notes", applicationName: "Notes"),
            CaptureApplicationSource(bundleIdentifier: "ru.qreata.studio", applicationName: "Qreata")
        ])

    func testEveryTargetCodableRoundTrips() throws {
        let rect = try NormalizedRect(x: 0.125, y: 0.25, width: 0.5, height: 0.5)
        let targets: [CaptureTarget] = [
            .display(CaptureDisplayTarget(displayID: 2, displayName: "External")),
            .window(CaptureWindowTarget(windowID: 42, owningApplicationBundleIdentifier: "com.example.notes", title: "Notes")),
            .application(CaptureApplicationTarget(bundleIdentifier: "com.example.notes", applicationName: "Notes")),
            .area(CaptureAreaTarget(displayID: 1, normalizedRect: rect))
        ]

        for target in targets {
            let data = try JSONEncoder().encode(target)
            XCTAssertEqual(try JSONDecoder().decode(CaptureTarget.self, from: data), target)
        }
    }

    func testInvalidNormalizedRectIsRejectedBothAtConstructionAndDecoding() throws {
        XCTAssertThrowsError(try NormalizedRect(x: 0.8, y: 0.1, width: 0.3, height: 0.2)) {
            XCTAssertEqual($0 as? CaptureTargetError,
                           .invalidNormalizedRect(x: 0.8, y: 0.1, width: 0.3, height: 0.2))
        }
        let json = "{\"x\":0,\"y\":0,\"width\":0,\"height\":1}"
        XCTAssertThrowsError(try JSONDecoder().decode(NormalizedRect.self, from: Data(json.utf8)))
    }

    func testExactWindowIdentityMatchRejectsRecycledWindowID() throws {
        let target = CaptureTarget.window(CaptureWindowTarget(windowID: 42,
                                                               owningApplicationBundleIdentifier: "com.example.other"))
        XCTAssertThrowsError(try CaptureTargetResolver.resolve(target, in: catalog)) {
            XCTAssertEqual($0 as? CaptureTargetError, .targetNotFound(.window))
        }
    }

    func testMissingDisplayDoesNotFallBackToMainDisplay() throws {
        let target = CaptureTarget.display(CaptureDisplayTarget(displayID: 404))
        XCTAssertThrowsError(try CaptureTargetResolver.resolve(target, in: catalog)) {
            XCTAssertEqual($0 as? CaptureTargetError, .targetNotFound(.display))
        }
    }

    func testOwnAppCannotBeSelectedAsApplicationOrWindow() throws {
        let app = CaptureTarget.application(CaptureApplicationTarget(bundleIdentifier: "ru.qreata.studio"))
        XCTAssertThrowsError(try CaptureTargetResolver.resolve(app, in: catalog,
                                                                ownApplicationBundleIdentifier: "ru.qreata.studio")) {
            XCTAssertEqual($0 as? CaptureTargetError, .ownApplicationCannotBeCaptured)
        }

        let window = CaptureTarget.window(CaptureWindowTarget(windowID: 99,
                                                               owningApplicationBundleIdentifier: "ru.qreata.studio"))
        XCTAssertThrowsError(try CaptureTargetResolver.resolve(window, in: catalog,
                                                                ownApplicationBundleIdentifier: "ru.qreata.studio")) {
            XCTAssertEqual($0 as? CaptureTargetError, .ownApplicationCannotBeCaptured)
        }
    }

    func testAreaMapsToLogicalSourcePointsAndBackingPixelsWithoutEscapingBounds() throws {
        let rect = try NormalizedRect(x: 0.1, y: 0.2, width: 0.5, height: 0.3)
        let target = CaptureTarget.area(CaptureAreaTarget(displayID: 1, normalizedRect: rect))
        let resolution = try CaptureTargetResolver.resolve(target, in: catalog)
        guard case let .area(display, sourceRectInPoints, outputPixelRect) = resolution else {
            return XCTFail("Expected an area resolution")
        }
        XCTAssertEqual(display, catalog.displays[0])
        XCTAssertEqual(sourceRectInPoints.x, 172.8, accuracy: 0.000_001)
        XCTAssertEqual(sourceRectInPoints.y, 223.4, accuracy: 0.000_001)
        XCTAssertEqual(sourceRectInPoints.width, 864, accuracy: 0.000_001)
        XCTAssertEqual(sourceRectInPoints.height, 335.1, accuracy: 0.000_001)
        XCTAssertEqual(outputPixelRect, CapturePixelRect(x: 345, y: 446, width: 1_729, height: 671))

        let edge = try NormalizedRect(x: 0.999, y: 0.999, width: 0.001, height: 0.001)
        let edgePixels = CaptureTargetResolver.outputPixelRect(for: edge,
                                                                in: CapturePixelSize(width: 3_456, height: 2_234))
        XCTAssertEqual(edgePixels, CapturePixelRect(x: 3_452, y: 2_231, width: 4, height: 3))
        XCTAssertLessThanOrEqual(edgePixels.x + edgePixels.width, 3_456)
        XCTAssertLessThanOrEqual(edgePixels.y + edgePixels.height, 2_234)
    }

    func testRetinaAreaKeepsSourceRectInPointsSeparateFromOutputPixels() throws {
        let rect = try NormalizedRect(x: 0.25, y: 0.5, width: 0.5, height: 0.25)
        let display = catalog.displays[0] // 1,728×1,117 points at 2× backing scale.

        XCTAssertEqual(CaptureTargetResolver.sourceRect(for: rect, in: display),
                       CaptureSourceRect(x: 432, y: 558.5, width: 864, height: 279.25))
        XCTAssertEqual(CaptureTargetResolver.outputPixelRect(for: rect,
                                                              in: try XCTUnwrap(display.pixelSize)),
                       CapturePixelRect(x: 864, y: 1_117, width: 1_728, height: 559))
    }

    func testPrivacyExclusionsAreEnforcedAndKeepOwnAppExcludedForDisplayFilters() throws {
        let appPolicy = CapturePrivacyPolicy(excludedApplicationBundleIdentifiers: ["com.example.notes"])
        let app = CaptureTarget.application(CaptureApplicationTarget(bundleIdentifier: "com.example.notes"))
        XCTAssertThrowsError(try CaptureTargetResolver.resolve(app, in: catalog, privacy: appPolicy)) {
            XCTAssertEqual($0 as? CaptureTargetError, .targetExcludedByPrivacy(.application))
        }

        let windowPolicy = CapturePrivacyPolicy(excludedWindowIDs: [42])
        let window = CaptureTarget.window(CaptureWindowTarget(windowID: 42,
                                                               owningApplicationBundleIdentifier: "com.example.notes"))
        XCTAssertThrowsError(try CaptureTargetResolver.resolve(window, in: catalog, privacy: windowPolicy)) {
            XCTAssertEqual($0 as? CaptureTargetError, .targetExcludedByPrivacy(.window))
        }

        XCTAssertEqual(appPolicy.effectiveExcludedApplicationBundleIdentifiers(
            ownApplicationBundleIdentifier: "ru.qreata.studio"),
            ["com.example.notes", "ru.qreata.studio"])
    }

    func testLegacyDefaultUsesExactMainDisplayInsteadOfCatalogueOrder() throws {
        let target = try CaptureTargetResolver.legacyDefault(in: catalog, mainDisplayID: 2)
        XCTAssertEqual(target, .display(CaptureDisplayTarget(displayID: 2)))
        XCTAssertThrowsError(try CaptureTargetResolver.legacyDefault(in: catalog, mainDisplayID: 404)) {
            XCTAssertEqual($0 as? CaptureTargetError, .targetNotFound(.display))
        }
    }

    func testApplicationSpanningDisplaysIsRejectedRatherThanSilentlyCroppingWindows() throws {
        let spanning = CaptureSourceCatalog(
            displays: catalog.displays,
            windows: catalog.windows,
            applications: [CaptureApplicationSource(bundleIdentifier: "com.example.notes", applicationName: "Notes",
                                                    captureDisplayID: nil, visibleDisplayIDs: [1, 2])])
        XCTAssertThrowsError(try CaptureTargetResolver.resolve(
            .application(CaptureApplicationTarget(bundleIdentifier: "com.example.notes")), in: spanning)) {
            XCTAssertEqual($0 as? CaptureTargetError, .applicationSpansMultipleDisplays)
        }
    }

    func testAreaPresetsProduceExplicitValidNormalizedRects() {
        XCTAssertEqual(CaptureAreaPreset.leftHalf.normalizedRect,
                       try? NormalizedRect(x: 0, y: 0, width: 0.5, height: 1))
        XCTAssertEqual(CaptureAreaPreset.bottomHalf.normalizedRect,
                       try? NormalizedRect(x: 0, y: 0.5, width: 1, height: 0.5))
    }
}
