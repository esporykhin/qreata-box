import AppKit
import ApplicationServices
import AVFoundation
import CoreML
import Foundation
import EditModel
import Recorder
import RenderEngine
import Transcription
import WhisperKit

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

/// Aggregate writer loss without printing from the media callback on every sample.
final class SmokeCaptureHealth: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [CaptureTrack: Int64] = [:]
    private var drops: [CaptureTrack: Int64] = [:]

    func receive(_ event: CaptureHealthEvent) {
        lock.lock()
        defer { lock.unlock() }
        switch event {
        case .sample(let track, _): samples[track, default: 0] += 1
        case .dropped(let track, let count): drops[track, default: 0] += count
        default: break
        }
    }

    func printSummary() {
        lock.lock()
        let counts = samples
        let losses = drops
        lock.unlock()
        for track in CaptureTrack.allCases {
            print("Capture health: \(track.rawValue) samples=\(counts[track, default: 0]) dropped=\(losses[track, default: 0])")
        }
    }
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
    let health = SmokeCaptureHealth()
    screen.setHealthReporter { health.receive($0) }
    cameraRecorder?.setHealthReporter { health.receive($0) }
    micRecorder?.setHealthReporter { health.receive($0) }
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
    health.printSummary()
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

// MARK: - sync-check

/// Probes `url`'s video/audio duration via `AVAsset` — `nil` if the file is missing,
/// unreadable, or has no loadable duration (never thrown: `sync-check` reports "unknown"
/// for a track rather than crashing over one bad file).
func probeDuration(at url: URL) async -> Double? {
    guard FileManager.default.fileExists(atPath: url.path) else { return nil }
    let asset = AVURLAsset(url: url)
    guard let duration = try? await asset.load(.duration) else { return nil }
    let seconds = duration.seconds
    guard seconds.isFinite, seconds >= 0 else { return nil }
    return seconds
}

func formatOptionalSeconds(_ value: Double?) -> String {
    guard let value else { return "?" }
    return String(format: "%.3fs", value)
}

/// For each track present in `project`'s manifest, prints: the file's actual (probed)
/// duration, its host-time start anchor, the computed `leadIn`, the session window
/// `[0, manifest.durationSeconds]`, and the file-time range that window maps to for that
/// track — flagging any track whose mapped range runs past its own file's actual duration,
/// which is a guaranteed desync/freeze (the timeline expects content the file doesn't
/// have). Pure math lives in `EditModel.SyncCheck` (unit-tested against this exact
/// project's real numbers in `SyncCheckTests`) — this just probes durations via `AVAsset`
/// and renders the table.
func runSyncCheck(_ args: [String]) async throws {
    guard let path = args.first else {
        throw SmokeError.usage("sync-check requires a path")
    }
    let projectURL = URL(fileURLWithPath: path)
    let store = ProjectStore()
    let manifest = try store.loadManifest(from: projectURL)

    // Modern recordings use independently sealed chunks. Do not compare their first
    // chunk against the top-level duration (which produced false DESYNC reports for
    // every recording longer than the five-second rotation window).
    if let mediaTracks = manifest.mediaTracks, !mediaTracks.isEmpty {
        var chunkDurations: [String: Double?] = [:]
        for track in mediaTracks {
            for chunk in track.chunks where chunk.state == .sealed {
                chunkDurations[chunk.relativePath] = await probeDuration(
                    at: projectURL.appendingPathComponent(chunk.relativePath))
            }
        }
        let rows = SyncCheck.chunkRows(manifest: manifest, fileDurations: chunkDurations)
        print("Chunk timeline: \(rows.count) sealed chunk(s)")
        var anyDesync = false
        for row in rows {
            let status = row.exceedsMediaDuration ? "DESYNC" : "OK"
            let sessionRange = String(format: "[%.3f, %.3f]", row.sessionStart, row.sessionEnd)
            let mediaDuration = String(format: "%.3fs", row.mediaDuration)
            print("\(row.role.rawValue) \(row.relativePath): session=\(sessionRange) media=\(mediaDuration) \(status)")
            anyDesync = anyDesync || row.exceedsMediaDuration
        }
        for coverage in SyncCheck.trackCoverageRows(manifest: manifest) {
            let status = coverage.hasCoverageFailure ? "GAP" : "OK"
            let sessionRange = String(format: "[%.3f, %.3f]", coverage.firstStart, coverage.lastEnd)
            let maximumGap = String(format: "%.3fs", coverage.maximumGap)
            print("\(coverage.role.rawValue) coverage: \(sessionRange) maxGap=\(maximumGap) \(status)")
            anyDesync = anyDesync || coverage.hasCoverageFailure
        }
        print(anyDesync ? "VERDICT: desync detected in chunk timeline." : "VERDICT: OK — every sealed chunk fits its declared session span.")
        if anyDesync { throw SmokeError.usage("sync-check detected chunk desync") }
        return
    }

    var fileDurations: [String: Double?] = [:]
    for file in [manifest.screenFile, manifest.cameraFile, manifest.micFile].compactMap({ $0 }) {
        let url = store.mediaURL(in: projectURL, file: file)
        fileDurations[file] = await probeDuration(at: url)
    }

    print("Session window: [0, \(String(format: "%.3f", manifest.durationSeconds))s]")
    print("sessionStartHostTime: \(manifest.sessionStartHostTime.map { String(format: "%.6f", $0) } ?? "nil")")
    print("")

    let rows = SyncCheck.rows(manifest: manifest, fileDurations: fileDurations)
    var anyDesync = false
    for row in rows {
        let leadInText = row.leadIn.map { String(format: "%+.3fs", $0) } ?? "n/a"
        let mappedText = String(format: "[%.3f, %.3f]s", row.mappedRangeStart, row.mappedRangeEnd)
        let fileDurationText = formatOptionalSeconds(row.fileDurationSeconds)
        let startHostTimeText = row.trackStartHostTime.map { String(format: "%.6f", $0) } ?? "nil"
        let flag = row.exceedsFileDuration ? "  <-- DESYNC: mapped range exceeds file duration" : ""
        if row.exceedsFileDuration { anyDesync = true }
        print("""
            \(row.name): fileDuration=\(fileDurationText) startHostTime=\(startHostTimeText) \
            leadIn=\(leadInText) mappedRange=\(mappedText)\(flag)
            """)
    }

    print("")
    if anyDesync {
        print("VERDICT: desync detected — at least one track's mapped range exceeds its actual file duration.")
    } else {
        print("VERDICT: OK — every track's mapped range fits within its actual file duration.")
    }
}

// MARK: - export

func runExport(_ args: [String]) async throws {
    guard args.count >= 2 else {
        throw SmokeError.usage("export requires <project.qreataproj> <out.mp4>")
    }
    let projectURL = URL(fileURLWithPath: args[0])
    let outputURL = URL(fileURLWithPath: args[1])

    let store = ProjectStore()
    let manifest = try store.loadManifest(from: projectURL)
    let state = try store.loadEditState(from: projectURL)

    print("Exporting \(projectURL.path) -> \(outputURL.path)")
    print("Manifest: \(manifest.width)x\(manifest.height) @ \(manifest.fps)fps, duration \(manifest.durationSeconds)s")

    let request = ExportRequest(projectURL: projectURL, state: state, manifest: manifest, outputURL: outputURL)
    let exporter = Exporter()

    var lastReportedDecile = -1
    do {
        try await exporter.export(request) { fraction in
            let decile = Int(fraction * 10)
            if decile != lastReportedDecile {
                lastReportedDecile = decile
                let percent = min(100, max(0, Int((fraction * 100).rounded())))
                print("Progress: \(percent)%")
            }
        }
    } catch {
        FileHandle.standardError.write("Export failed: \(describe(error))\n".data(using: .utf8)!)
        exit(1)
    }

    let size = fileSize(at: outputURL)
    let asset = AVURLAsset(url: outputURL)
    let duration = try await asset.load(.duration).seconds
    let videoTracks = try await asset.loadTracks(withMediaType: .video)
    var dimensionsText = "unknown"
    if let track = videoTracks.first {
        let naturalSize = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let size = naturalSize.applying(transform)
        dimensionsText = "\(abs(Int(size.width)))x\(abs(Int(size.height)))"
    }
    let isPlayable = try await asset.load(.isPlayable)

    print("Export complete: \(formatBytes(size)), duration \(duration)s, dimensions \(dimensionsText), playable \(isPlayable)")
}

// MARK: - transcribe

/// `MLComputeUnits` isn't `CustomStringConvertible`; matches back against
/// `ComputeUnitsOption` for a readable benchmark label.
func describeComputeUnits(_ units: MLComputeUnits) -> String {
    ComputeUnitsOption.allCases.first { $0.mlComputeUnits == units }?.rawValue ?? "unknown"
}

func runTranscribe(_ args: [String]) async throws {
    var path: String?
    var model = WhisperKitEngineLive.defaultModel
    // Testing-only seam: qreata-smoke is a bare executable, so
    // `WhisperKitEngineLive.defaultBundledResourcesFolder` (`Bundle.main.resourceURL`)
    // never resolves to a real `.app`'s `Contents/Resources/Models` — this flag lets the
    // offline-bundled path be exercised/proven from the CLI by pointing it at a built
    // `Qreata.app`'s Resources/Models (or any Vendor/Models-shaped folder) directly.
    var bundledResourcesPath: String?
    // Benchmark seam: overrides the encoder/decoder compute units per run so
    // cold/warm-load and decode time can be measured across `MLComputeUnits`
    // configurations (see `ComputeUnitsOption`) without touching the app's default.
    var audioCompute: ComputeUnitsOption?
    var textCompute: ComputeUnitsOption?
    var iterator = args.makeIterator()
    while let arg = iterator.next() {
        switch arg {
        case "--model":
            guard let value = iterator.next() else {
                throw SmokeError.usage("--model requires a value (e.g. base, small)")
            }
            model = value
        case "--bundled":
            guard let value = iterator.next() else {
                throw SmokeError.usage("--bundled requires a path to a Resources/Models-shaped folder")
            }
            bundledResourcesPath = value
        case "--audio-compute":
            guard let value = iterator.next(), let option = ComputeUnitsOption(rawValue: value) else {
                throw SmokeError.usage("--audio-compute requires one of \(ComputeUnitsOption.allCases.map(\.rawValue))")
            }
            audioCompute = option
        case "--text-compute":
            guard let value = iterator.next(), let option = ComputeUnitsOption(rawValue: value) else {
                throw SmokeError.usage("--text-compute requires one of \(ComputeUnitsOption.allCases.map(\.rawValue))")
            }
            textCompute = option
        default:
            guard path == nil else { throw SmokeError.usage("unexpected argument: \(arg)") }
            path = arg
        }
    }
    guard let path else {
        throw SmokeError.usage("transcribe requires a path")
    }
    let projectURL = URL(fileURLWithPath: path)
    let store = ProjectStore()
    let manifest = try store.loadManifest(from: projectURL)
    guard let micFile = manifest.micFile else {
        throw SmokeError.usage("project has no mic track (manifest.micFile is nil)")
    }
    let micURL = store.mediaURL(in: projectURL, file: micFile)

    let asset = AVURLAsset(url: micURL)
    let audioDuration = try await asset.load(.duration).seconds

    let bundledResourcesFolder = bundledResourcesPath.map { URL(fileURLWithPath: $0) }
        ?? WhisperKitEngineLive.defaultBundledResourcesFolder
    let defaultCompute = WhisperKitEngineLive.defaultComputeOptions
    let computeOptions = ModelComputeOptions(
        melCompute: defaultCompute.melCompute,
        audioEncoderCompute: audioCompute?.mlComputeUnits ?? defaultCompute.audioEncoderCompute,
        textDecoderCompute: textCompute?.mlComputeUnits ?? defaultCompute.textDecoderCompute)
    let engine = WhisperKitEngineLive(model: model, bundledResourcesFolder: bundledResourcesFolder,
                                       computeOptions: computeOptions)
    let locale = "auto"

    print("Engine: WhisperKitEngineLive (WhisperKit, CoreML, on-device)")
    print("Model: \(model), locale \(locale), models cached at \(engine.modelFolder.path)")
    print("Compute: audio=\(describeComputeUnits(computeOptions.audioEncoderCompute)), text=\(describeComputeUnits(computeOptions.textDecoderCompute))")
    print("Bundled resources: \(bundledResourcesFolder?.path ?? "none (download path)")")
    print("Audio: \(micURL.lastPathComponent), duration \(String(format: "%.2f", audioDuration))s")

    let clock = ContinuousClock()
    let start = clock.now
    // `WhisperKitEngineLive.transcribe` reports progress(0.4) right after the CoreML
    // pipeline finishes loading/compiling and before decoding starts (see its doc
    // comment) — that milestone is the load/decode split point. `loadDoneAt` is set once,
    // on the first progress callback at/above 0.4.
    var loadDoneAt: ContinuousClock.Instant?
    let transcript = try await engine.transcribe(audioURL: micURL, locale: locale) { fraction in
        print("Progress: \(Int(fraction * 100))%")
        if loadDoneAt == nil, fraction >= 0.4 {
            loadDoneAt = clock.now
        }
    }
    let end = clock.now
    let wallSeconds = seconds(start.duration(to: end))
    let loadSeconds = loadDoneAt.map { seconds(start.duration(to: $0)) }
    let decodeSeconds = loadDoneAt.map { seconds($0.duration(to: end)) }

    let rtf = audioDuration > 0 ? wallSeconds / audioDuration : 0
    print("Wall-clock: \(String(format: "%.2f", wallSeconds))s")
    if let loadSeconds, let decodeSeconds {
        print("  model-load: \(String(format: "%.0f", loadSeconds * 1000))ms, decode: \(String(format: "%.0f", decodeSeconds * 1000))ms")
    }
    print("Audio duration: \(String(format: "%.2f", audioDuration))s")
    print("Realtime factor (wall/audio): \(String(format: "%.3f", rtf))")
    print("Segment count: \(transcript.segments.count)")
    print("First 5 segments:")
    for segment in transcript.segments.prefix(5) {
        print("  [\(formatTimestamp(segment.start))-\(formatTimestamp(segment.end))] \(segment.text)")
    }
}

func seconds(_ duration: Duration) -> Double {
    let components = duration.components
    return Double(components.seconds) + Double(components.attoseconds) / 1e18
}

func formatTimestamp(_ seconds: Double) -> String {
    let total = max(0, Int(seconds.rounded()))
    return String(format: "%02d:%02d", total / 60, total % 60)
}

// MARK: - entry point

func printUsage() {
    print("""
    Usage:
      qreata-smoke record [seconds] [--camera] [--mic] [--preset 720|1080|4k|native]
      qreata-smoke validate <path.qreataproj>
      qreata-smoke export <path.qreataproj> <out.mp4>
      qreata-smoke sync-check <path.qreataproj>
      qreata-smoke transcribe <path.qreataproj> [--model base|small|...] [--bundled <Resources/Models path>]
    """)
}

func describe(_ error: Error) -> String {
    if let smokeError = error as? SmokeError { return smokeError.description }
    return String(describing: error)
}

// Unbuffered so output isn't lost if the process aborts mid-command (e.g. a TCC
// crash from `transcribe` when speech-recognition authorization is denied/undetermined).
setvbuf(stdout, nil, _IONBF, 0)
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
    case "export":
        try await runExport(rest)
    case "sync-check":
        try await runSyncCheck(rest)
    case "transcribe":
        try await runTranscribe(rest)
    default:
        printUsage()
        exit(1)
    }
} catch {
    FileHandle.standardError.write("Error: \(describe(error))\n".data(using: .utf8)!)
    exit(1)
}
