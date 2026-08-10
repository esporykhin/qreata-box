import XCTest
@testable import RenderEngine
import EditModel

final class BackgroundSpecTests: XCTestCase {

    private let projectURL = URL(fileURLWithPath: "/tmp/project", isDirectory: true)

    // MARK: - Solid: hex parsing

    func test_solid_threeDigitHexWithHash_parsesExpandedRGBA() {
        let state = BackgroundState(type: .solid, color: "#fff")

        let spec = BackgroundSpec.parse(state, projectURL: projectURL)

        XCTAssertEqual(spec, .solid(RGBA(r: 1, g: 1, b: 1, a: 1)))
    }

    func test_solid_sixDigitHexWithHash_parsesExactRGBA() {
        let state = BackgroundState(type: .solid, color: "#F43F5E")

        let spec = BackgroundSpec.parse(state, projectURL: projectURL)

        XCTAssertEqual(spec, .solid(RGBA(r: 244.0 / 255.0, g: 63.0 / 255.0, b: 94.0 / 255.0, a: 1)))
    }

    func test_solid_hexWithoutHash_parsesSameAsWithHash() {
        let state = BackgroundState(type: .solid, color: "F43F5E")

        let spec = BackgroundSpec.parse(state, projectURL: projectURL)

        XCTAssertEqual(spec, .solid(RGBA(r: 244.0 / 255.0, g: 63.0 / 255.0, b: 94.0 / 255.0, a: 1)))
    }

    func test_solid_hexIsCaseInsensitive() {
        let upper = BackgroundState(type: .solid, color: "#F43F5E")
        let lower = BackgroundState(type: .solid, color: "#f43f5e")

        XCTAssertEqual(BackgroundSpec.parse(upper, projectURL: projectURL),
                       BackgroundSpec.parse(lower, projectURL: projectURL))
    }

    func test_solid_garbageColor_fallsBackToDarkDefault() {
        let state = BackgroundState(type: .solid, color: "not-a-color")

        let spec = BackgroundSpec.parse(state, projectURL: projectURL)

        XCTAssertEqual(spec, .solid(RGBA(r: 0x14.doubleValue, g: 0x14.doubleValue, b: 0x18.doubleValue, a: 1)))
    }

    func test_solid_nilColor_fallsBackToDarkDefault() {
        let state = BackgroundState(type: .solid, color: nil)

        let spec = BackgroundSpec.parse(state, projectURL: projectURL)

        XCTAssertEqual(spec, .solid(RGBA(r: 0x14.doubleValue, g: 0x14.doubleValue, b: 0x18.doubleValue, a: 1)))
    }

    func test_solid_wrongLengthHex_fallsBackToDarkDefault() {
        let state = BackgroundState(type: .solid, color: "#12345")

        let spec = BackgroundSpec.parse(state, projectURL: projectURL)

        XCTAssertEqual(spec, .solid(RGBA(r: 0x14.doubleValue, g: 0x14.doubleValue, b: 0x18.doubleValue, a: 1)))
    }

    // MARK: - Gradient

    func test_gradient_validColors_parsesFromToAndAngle() {
        let state = BackgroundState(type: .gradient, gradientFrom: "#000000", gradientTo: "#ffffff", gradientAngle: 45)

        let spec = BackgroundSpec.parse(state, projectURL: projectURL)

        XCTAssertEqual(spec, .gradient(from: RGBA(r: 0, g: 0, b: 0, a: 1),
                                        to: RGBA(r: 1, g: 1, b: 1, a: 1),
                                        angleDegrees: 45))
    }

    func test_gradient_missingAngle_defaultsToZero() {
        let state = BackgroundState(type: .gradient, gradientFrom: "#000000", gradientTo: "#ffffff")

        let spec = BackgroundSpec.parse(state, projectURL: projectURL)

        XCTAssertEqual(spec, .gradient(from: RGBA(r: 0, g: 0, b: 0, a: 1),
                                        to: RGBA(r: 1, g: 1, b: 1, a: 1),
                                        angleDegrees: 0))
    }

    func test_gradient_invalidFromColor_fallsBackToDarkDefaultForThatStop() {
        let state = BackgroundState(type: .gradient, gradientFrom: "garbage", gradientTo: "#ffffff", gradientAngle: 90)

        let spec = BackgroundSpec.parse(state, projectURL: projectURL)

        XCTAssertEqual(spec, .gradient(from: RGBA(r: 0x14.doubleValue, g: 0x14.doubleValue, b: 0x18.doubleValue, a: 1),
                                        to: RGBA(r: 1, g: 1, b: 1, a: 1),
                                        angleDegrees: 90))
    }

    // MARK: - Blur

    func test_blur_alwaysMapsToBlurPlaceholder() {
        let state = BackgroundState(type: .blur, blurAmount: 20)

        let spec = BackgroundSpec.parse(state, projectURL: projectURL)

        XCTAssertEqual(spec, .blurPlaceholder)
    }

    // MARK: - Image

    func test_image_absoluteURL_usedAsIs() {
        let state = BackgroundState(type: .image, imageUrl: "file:///Users/me/bg.png")

        let spec = BackgroundSpec.parse(state, projectURL: projectURL)

        XCTAssertEqual(spec, .image(URL(string: "file:///Users/me/bg.png")!))
    }

    func test_image_absoluteFilesystemPath_usedAsFileURL() {
        let state = BackgroundState(type: .image, imageUrl: "/Users/me/bg.png")

        let spec = BackgroundSpec.parse(state, projectURL: projectURL)

        XCTAssertEqual(spec, .image(URL(fileURLWithPath: "/Users/me/bg.png")))
    }

    func test_image_relativePath_resolvedAgainstProjectURL() {
        let state = BackgroundState(type: .image, imageUrl: "assets/bg.png")

        let spec = BackgroundSpec.parse(state, projectURL: projectURL)

        XCTAssertEqual(spec, .image(projectURL.appendingPathComponent("assets/bg.png")))
    }

    func test_image_missingURL_fallsBackToDarkSolid() {
        let state = BackgroundState(type: .image, imageUrl: nil)

        let spec = BackgroundSpec.parse(state, projectURL: projectURL)

        XCTAssertEqual(spec, .solid(RGBA(r: 0x14.doubleValue, g: 0x14.doubleValue, b: 0x18.doubleValue, a: 1)))
    }

    // MARK: - Gradient endpoint math (pure)

    func test_gradientEndpoints_zeroDegrees_isHorizontalLeftToRight() {
        let endpoints = BackgroundSpec.gradientEndpoints(angleDegrees: 0, width: 100, height: 50)

        XCTAssertEqual(endpoints.start.x, 0, accuracy: 0.0001)
        XCTAssertEqual(endpoints.start.y, 25, accuracy: 0.0001)
        XCTAssertEqual(endpoints.end.x, 100, accuracy: 0.0001)
        XCTAssertEqual(endpoints.end.y, 25, accuracy: 0.0001)
    }

    func test_gradientEndpoints_ninetyDegrees_isBottomToTop() {
        let endpoints = BackgroundSpec.gradientEndpoints(angleDegrees: 90, width: 100, height: 50)

        XCTAssertEqual(endpoints.start.x, 50, accuracy: 0.0001)
        XCTAssertEqual(endpoints.start.y, 0, accuracy: 0.0001)
        XCTAssertEqual(endpoints.end.x, 50, accuracy: 0.0001)
        XCTAssertEqual(endpoints.end.y, 50, accuracy: 0.0001)
    }

    func test_gradientEndpoints_oneEightyDegrees_isHorizontalRightToLeft() {
        let endpoints = BackgroundSpec.gradientEndpoints(angleDegrees: 180, width: 100, height: 50)

        XCTAssertEqual(endpoints.start.x, 100, accuracy: 0.0001)
        XCTAssertEqual(endpoints.start.y, 25, accuracy: 0.0001)
        XCTAssertEqual(endpoints.end.x, 0, accuracy: 0.0001)
        XCTAssertEqual(endpoints.end.y, 25, accuracy: 0.0001)
    }
}

private extension Int {
    var doubleValue: Double { Double(self) / 255.0 }
}
