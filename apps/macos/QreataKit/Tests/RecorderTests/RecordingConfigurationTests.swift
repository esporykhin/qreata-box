import EditModel
import XCTest
@testable import Recorder

final class RecordingConfigurationTests: XCTestCase {
    func testDefaults() {
        let c = RecordingConfiguration()
        XCTAssertEqual(c.preset, .p1080)
        XCTAssertEqual(c.fps, 30)
        XCTAssertFalse(c.captureCamera)
        XCTAssertFalse(c.captureMic)
        XCTAssertNil(c.cameraBackground)
        XCTAssertTrue(c.cursorEnabled)
        XCTAssertEqual(c.mode, .screen)
        XCTAssertEqual(c.cameraCanvasFormat, .portrait)
    }

    func testCameraOnlyCanvasDimensionsFollowFormatAndQuality() {
        XCTAssertEqual(RecordingConfiguration(preset: .p1080, mode: .cameraOnly,
                                               cameraCanvasFormat: .portrait).cameraOnlyDimensions,
                       Dimensions(width: 1080, height: 1920))
        XCTAssertEqual(RecordingConfiguration(preset: .p720, mode: .cameraOnly,
                                               cameraCanvasFormat: .landscape).cameraOnlyDimensions,
                       Dimensions(width: 1280, height: 720))
        XCTAssertEqual(RecordingConfiguration(preset: .p1080, mode: .cameraOnly,
                                               cameraCanvasFormat: .square).cameraOnlyDimensions,
                       Dimensions(width: 1080, height: 1080))
    }

    func testCameraBackgroundIsCarriedThrough() {
        let c = RecordingConfiguration(captureCamera: true, cameraBackground: .color(hex: "#F43F5E"))
        XCTAssertEqual(c.cameraBackground, .color(hex: "#F43F5E"))
    }

    func testCursorEnabledIsCarriedThrough() {
        let c = RecordingConfiguration(cursorEnabled: false)
        XCTAssertFalse(c.cursorEnabled)
    }

    func testFixedPresetFitsAspect() {
        let c = RecordingConfiguration(preset: .p1080)
        // 16:10 дисплей 3456×2234 → высота 1080, ширина 1670.4 → 1670 (кратно 2)
        let d = c.dimensions(nativeWidth: 3456, nativeHeight: 2234, scaleFactor: 2)
        XCTAssertEqual(d.height, 1080)
        XCTAssertEqual(d.width, 1670)
        XCTAssertEqual(d.width % 2, 0)
    }

    func testNativeUsesScaleCappedAtTwo() {
        let c = RecordingConfiguration(preset: .native)
        let d = c.dimensions(nativeWidth: 1728, nativeHeight: 1117, scaleFactor: 3)
        XCTAssertEqual(d.width, 3456)
        XCTAssertEqual(d.height, 2234)
    }

    func testEvenDimensions() {
        let c = RecordingConfiguration(preset: .p720)
        // 4:3 1024×768 → высота 720, ширина 960
        let d = c.dimensions(nativeWidth: 1024, nativeHeight: 768, scaleFactor: 1)
        XCTAssertEqual(d, .init(width: 960, height: 720))
        // нечётная целевая ширина округляется вниз до чётной
        let odd = c.dimensions(nativeWidth: 1366, nativeHeight: 768, scaleFactor: 1)
        XCTAssertEqual(odd.width % 2, 0)
        XCTAssertEqual(odd.height, 720)
    }

    func testBitrates() {
        XCTAssertEqual(RecordingConfiguration(preset: .p720).videoBitrate, 4_000_000)
        XCTAssertEqual(RecordingConfiguration(preset: .p1080).videoBitrate, 8_000_000)
        XCTAssertEqual(RecordingConfiguration(preset: .p4k).videoBitrate, 16_000_000)
        XCTAssertEqual(RecordingConfiguration(preset: .native).videoBitrate, 10_000_000)
        XCTAssertEqual(RecordingConfiguration.audioBitrate, 128_000)
    }
}
