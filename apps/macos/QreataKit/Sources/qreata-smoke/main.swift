import AppKit
import ApplicationServices
import Foundation
import EditModel
import Recorder

// MARK: - Errors

enum SmokeError: Error, CustomStringConvertible {
    case usage(String)

    var description: String {
        switch self {
        case .usage(let message): message
        }
    }
}

// MARK: - Argument parsing

struct RecordOptions {
    let seconds: Double
    let camera: Bool
    let mic: Bool
    let preset: QualityPreset
}

func parsePreset(_ value: String) -> QualityPreset? {
    switch value {
    case "720": .p720
    case "1080": .p1080
    case "4k": .p4k
    case "native": .native
    default: nil
    }
}

func parseRecordOptions(_ args: [String]) throws -> RecordOptions {
    var seconds = 5.0
    var camera = false
    var mic = false
    var preset = QualityPreset.p1080
    var positionalConsumed = false

    var iterator = args.makeIterator()
    while let arg = iterator.next() {
        switch arg {
        case "--camera":
            camera = true
        case "--mic":
            mic = true
        case "--preset":
            guard let value = iterator.next(), let parsed = parsePreset(value) else {
                throw SmokeError.usage("--preset requires one of 720|1080|4k|native")
            }
            preset = parsed
        default:
            guard !positionalConsumed, let value = Double(arg) else {
                throw SmokeError.usage("unexpected argument: \(arg)")
            }
            seconds = value
            positionalConsumed = true
        }
    }
    return RecordOptions(seconds: seconds, camera: camera, mic: mic, preset: preset)
}

// MARK: - Helpers

func timestampSuffix(now: Date = Date()) -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyyMMdd-HHmmss"
    formatter.timeZone = TimeZone.current
    return formatter.string(from: now)
}

func smokeProjectURL(now: Date = Date()) -> URL {
    let desktop = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
    return desktop.appendingPathComponent("QreataSmoke-\(timestampSuffix(now: now)).qreataproj")
}

func fileSize(at url: URL) -> Int64 {
    guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
          let size = attributes[.size] as? Int64 else { return 0 }
    return size
}

func formatBytes(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

// MARK: - record

/// Blocks the calling (main) thread while still servicing the run loop, so AppKit sources
/// (the move-position `Timer` and, when available, the click `NSEvent` monitor) actually
/// get to fire. `Task.sleep` alone does not pump the run loop in a CLI with no
/// `NSApplication`, so neither would ever fire during a plain sleep.
@MainActor
func pumpRunLoop(for seconds: Double) {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
}

/// Normalizes a screen-coordinate point (bottom-left origin) against the main screen's
/// frame into the 0...1, top-left-origin space `cursor.json` expects.
func normalizedScreenPoint(_ point: CGPoint) -> (x: Double, y: Double)? {
    guard let frame = NSScreen.main?.frame, frame.width > 0, frame.height > 0 else { return nil }
    let x = (point.x - frame.minX) / frame.width
    let y = 1 - (point.y - frame.minY) / frame.height
    return (Double(x), Double(y))
}

/// Polls the mouse position at ~60Hz via `NSEvent.mouseLocation`, which needs no
/// permission at all (unlike a global `mouseMoved` monitor, which is silently a no-op
/// without Accessibility trust). This is the sole source of move events; the accumulator's
/// own `moveSampleInterval` throttling dedupes samples, so polling unconditionally is fine.
func startMovePolling(session: RecordingSession) -> Timer {
    Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { _ in
        guard let point = normalizedScreenPoint(NSEvent.mouseLocation) else { return }
        session.cursor.recordMove(t: session.elapsed(), x: point.x, y: point.y)
    }
}

/// Global monitor kept only for clicks — those still need Accessibility trust, but unlike
/// moves there's no permission-free alternative for detecting mouse-down/up system-wide.
func startClickMonitor(session: RecordingSession) -> Any? {
    NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
        guard let point = normalizedScreenPoint(event.locationInWindow) else { return }
        let t = session.elapsed()
        switch event.type {
        case .leftMouseDown:
            session.cursor.recordClick(t: t, x: point.x, y: point.y, down: true)
        case .leftMouseUp:
            session.cursor.recordClick(t: t, x: point.x, y: point.y, down: false)
        default:
            break
        }
    }
}

func printSummary(at projectURL: URL) throws {
    let store = ProjectStore()
    let manifest = try store.loadManifest(from: projectURL)
    print("Manifest: \(manifest.width)x\(manifest.height) @ \(manifest.fps)fps, duration \(manifest.durationSeconds)s")
    for file in [manifest.screenFile, manifest.cameraFile, manifest.micFile, manifest.cursorFile].compactMap({ $0 }) {
        let url = store.mediaURL(in: projectURL, file: file)
        print("  \(file): \(formatBytes(fileSize(at: url)))")
    }
}

/// `@MainActor` so the whole recording pass — including the wait — runs pinned to the
/// main thread. `NSEvent.addGlobalMonitorForEvents` callbacks are delivered through the
/// main thread's `CFRunLoop`; if this hopped to a background thread while awaiting,
/// `pumpRunLoop` would be pumping the wrong thread's run loop and cursor events would
/// still never arrive.
@MainActor
func runRecord(_ args: [String]) async throws {
    let options = try parseRecordOptions(args)
    let display = try await DisplayInfo.mainDisplay()
    let configuration = RecordingConfiguration(preset: options.preset, fps: 30,
                                               captureCamera: options.camera, captureMic: options.mic)
    let dimensions = configuration.dimensions(nativeWidth: display.width, nativeHeight: display.height,
                                              scaleFactor: display.scaleFactor)

    let screen = ScreenTrackRecorderLive(display: display, configuration: configuration, dimensions: dimensions)
    let cameraRecorder = options.camera ? CameraTrackRecorderLive() : nil
    let micRecorder = options.mic ? MicTrackRecorderLive() : nil
    let tracks = RecordingTracks(screen: screen, camera: cameraRecorder, mic: micRecorder)
    let store = ProjectStore()
    let session = RecordingSession(store: store, tracks: tracks, configuration: configuration)

    let projectURL = smokeProjectURL()
    print("Recording \(options.seconds)s to \(projectURL.path)")
    try await session.start(projectURL: projectURL, dimensions: dimensions)

    // Moves are polled unconditionally — no permission needed and no reliance on the
    // global monitor actually firing.
    let moveTimer = startMovePolling(session: session)

    var clickMonitor: Any?
    if AXIsProcessTrusted() {
        clickMonitor = startClickMonitor(session: session)
        if clickMonitor == nil {
            print("Warning: no global event monitor available — recording without click capture")
        }
    } else {
        print("""
        Warning: Accessibility permission not granted for this terminal — click capture \
        disabled (moves are always captured). Grant it in System Settings → Privacy & \
        Security → Accessibility, then re-run for clicks too.
        """)
    }

    pumpRunLoop(for: options.seconds)

    moveTimer.invalidate()
    if let clickMonitor {
        NSEvent.removeMonitor(clickMonitor)
    }

    let resultURL = try await session.stop()
    let moveEventCount = session.cursor.timeline.events.filter { $0.type == .move }.count
    if moveEventCount == 0 {
        print("Notice: move polling was active for the whole recording but captured no events — likely a real bug")
    }
    try printSummary(at: resultURL)
}

// MARK: - validate

func runValidate(_ args: [String]) throws {
    guard let path = args.first else {
        throw SmokeError.usage("validate requires a path")
    }
    let projectURL = URL(fileURLWithPath: path)
    let store = ProjectStore()

    let manifest = try store.loadManifest(from: projectURL)
    print("project.json OK: \(manifest.width)x\(manifest.height) @ \(manifest.fps)fps, duration \(manifest.durationSeconds)s")

    let editState = try store.loadEditState(from: projectURL)
    print("edit.json OK: \(editState.segments.count) segment(s), \(editState.zoomRegions.count) zoom region(s)")

    if let cursorFile = manifest.cursorFile {
        let cursorURL = store.mediaURL(in: projectURL, file: cursorFile)
        let data = try Data(contentsOf: cursorURL)
        let timeline = try JSONDecoder().decode(CursorTimeline.self, from: data)
        print("cursor.json OK: \(timeline.events.count) event(s)")
    } else {
        print("cursor.json: none referenced in manifest")
    }
}

// MARK: - entry point

func printUsage() {
    print("""
    Usage:
      qreata-smoke record [seconds] [--camera] [--mic] [--preset 720|1080|4k|native]
      qreata-smoke validate <path.qreataproj>
    """)
}

func describe(_ error: Error) -> String {
    if let smokeError = error as? SmokeError { return smokeError.description }
    return String(describing: error)
}

let arguments = Array(CommandLine.arguments.dropFirst())

guard let command = arguments.first else {
    printUsage()
    exit(1)
}

let rest = Array(arguments.dropFirst())

do {
    switch command {
    case "record":
        try await runRecord(rest)
    case "validate":
        try runValidate(rest)
    default:
        printUsage()
        exit(1)
    }
} catch {
    FileHandle.standardError.write("Error: \(describe(error))\n".data(using: .utf8)!)
    exit(1)
}
