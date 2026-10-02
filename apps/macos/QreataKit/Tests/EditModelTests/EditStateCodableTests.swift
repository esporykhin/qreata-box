import XCTest
@testable import EditModel

final class EditStateCodableTests: XCTestCase {
    // JSON из веб-версии должен декодироваться без потерь
    func testDecodesWebEditStateJSON() throws {
        let json = """
        {"version":1,
         "segments":[{"id":"s1","start":0,"end":12.5}],
         "zoomRegions":[{"id":"z1","startTime":1,"endTime":3,"zoom":2.0,
                         "x":50,"y":40,"easeIn":0.5,"easeOut":0.5}],
         "background":{"type":"gradient","gradientFrom":"#111","gradientTo":"#222","gradientAngle":45},
         "videoPadding":16,"videoBorderRadius":12,
         "updatedAt":"2026-08-09T10:00:00.000Z"}
        """.data(using: .utf8)!
        let state = try JSONDecoder().decode(EditState.self, from: json)
        XCTAssertEqual(state.segments, [EditSegment(id: "s1", start: 0, end: 12.5)])
        XCTAssertEqual(state.zoomRegions.first?.zoom, 2.0)
        XCTAssertEqual(state.background.type, .gradient)
        XCTAssertNil(state.cameraLayer) // web-JSON без cameraLayer валиден
        XCTAssertNil(state.cursorLayer)
        XCTAssertNil(state.privacyRegions) // старый JSON без cursorLayer тоже валиден
        XCTAssertNil(state.audioMix) // и до появления независимого микса
    }

    // MARK: - CursorLayer

    func testCursorLayerRoundTrips() throws {
        var state = EditState.initial(duration: 10, now: "2026-08-09T10:00:00.000Z")
        state.cursorLayer = CursorLayer(enabled: false, size: 1.8, clickHighlight: false)
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(EditState.self, from: data)
        XCTAssertEqual(decoded, state)
        XCTAssertEqual(decoded.cursorLayer, CursorLayer(enabled: false, size: 1.8, clickHighlight: false))
    }

    func testOldJSONWithoutCursorLayerDecodesToNil() throws {
        let json = """
        {"version":1,
         "segments":[{"id":"s1","start":0,"end":10}],
         "zoomRegions":[],
         "background":{"type":"solid","color":"#0f172a"},
         "videoPadding":0,"videoBorderRadius":0,
         "updatedAt":"2026-08-09T10:00:00.000Z"}
        """.data(using: .utf8)!
        let state = try JSONDecoder().decode(EditState.self, from: json)
        XCTAssertNil(state.cursorLayer)
    }

    func testOldCursorLayerWithoutAutoZoomDecodesDisabled() throws {
        let json = """
        {"enabled":true,"size":1.2,"clickHighlight":true}
        """.data(using: .utf8)!

        let layer = try JSONDecoder().decode(CursorLayer.self, from: json)

        XCTAssertFalse(layer.autoZoomOnClicks)
        XCTAssertEqual(layer.size, 1.2)
    }

    func testRoundTripPreservesState() throws {
        var state = EditState.initial(duration: 10, now: "2026-08-09T10:00:00.000Z")
        state.cameraLayer = CameraLayer(
            enabled: true, shape: .circle, x: 90, y: 90, size: 20,
            hiddenRanges: [TimeRange(start: 2, end: 4)])
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(EditState.self, from: data)
        XCTAssertEqual(decoded, state)
    }

    func testInitialStateHasSingleFullSegment() {
        let state = EditState.initial(duration: 42, now: "t")
        XCTAssertEqual(state.segments.count, 1)
        XCTAssertEqual(state.segments[0].start, 0)
        XCTAssertEqual(state.segments[0].end, 42)
        XCTAssertEqual(state.version, 1)
        XCTAssertEqual(AudioMixState.effective(state.audioMix), AudioMixState())
    }

    // MARK: - AudioMixState

    func testAudioMixRoundTripsAndOldProjectsKeepNeutralDefaults() throws {
        var state = EditState.initial(duration: 10, now: "t")
        state.audioMix = AudioMixState(systemGain: 0.4, microphoneGain: 1.6,
                                       systemMuted: true, microphoneMuted: false)

        let decoded = try JSONDecoder().decode(EditState.self, from: JSONEncoder().encode(state))

        XCTAssertEqual(decoded.audioMix, state.audioMix)
        XCTAssertEqual(AudioMixState.effective(decoded.audioMix).microphoneGain, 1.6)
    }

    func testAudioMixEffectiveClampsMalformedGains() {
        let value = AudioMixState.effective(AudioMixState(systemGain: -4, microphoneGain: 99))
        XCTAssertEqual(value.systemGain, 0)
        XCTAssertEqual(value.microphoneGain, 2)
    }

    // MARK: - CameraBackgroundEffect

    func testCameraBackgroundBlurRoundTrips() throws {
        let effect = CameraBackgroundEffect.blur(intensity: 0.7)
        let data = try JSONEncoder().encode(effect)
        XCTAssertEqual(try JSONDecoder().decode(CameraBackgroundEffect.self, from: data), effect)

        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(json.contains("\"kind\":\"blur\""))
        XCTAssertTrue(json.contains("\"intensity\":0.7"))
    }

    func testCameraBackgroundColorRoundTrips() throws {
        let effect = CameraBackgroundEffect.color(hex: "#141418")
        let data = try JSONEncoder().encode(effect)
        XCTAssertEqual(try JSONDecoder().decode(CameraBackgroundEffect.self, from: data), effect)

        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(json.contains("\"kind\":\"color\""))
        XCTAssertTrue(json.contains("\"hex\":\"#141418\""))
    }

    func testCameraLayerRoundTripsWithBackground() throws {
        var state = EditState.initial(duration: 10, now: "2026-08-09T10:00:00.000Z")
        state.cameraLayer = CameraLayer(
            enabled: true, shape: .circle, x: 90, y: 90, size: 20,
            hiddenRanges: [], background: .blur(intensity: 0.5))
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(EditState.self, from: data)
        XCTAssertEqual(decoded, state)
        XCTAssertEqual(decoded.cameraLayer?.background, .blur(intensity: 0.5))
    }

    func testCameraLayerJSONWithoutBackgroundDecodesToNil() throws {
        let json = """
        {"enabled":true,"shape":"circle","x":90,"y":90,"size":20,"hiddenRanges":[]}
        """.data(using: .utf8)!
        let layer = try JSONDecoder().decode(CameraLayer.self, from: json)
        XCTAssertNil(layer.background)
        XCTAssertTrue(layer.enabled)
    }

    func testCameraLayerJSONWithUnknownBackgroundKindDecodesToNil() throws {
        let json = """
        {"enabled":true,"shape":"circle","x":90,"y":90,"size":20,"hiddenRanges":[],
         "background":{"kind":"portrait-mode","strength":1}}
        """.data(using: .utf8)!
        let layer = try JSONDecoder().decode(CameraLayer.self, from: json)
        XCTAssertNil(layer.background)
        XCTAssertTrue(layer.enabled) // rest of the layer still decodes fine
    }
}
