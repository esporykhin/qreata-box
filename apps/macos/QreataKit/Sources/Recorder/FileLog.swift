import Foundation

/// Minimal file-based diagnostics log, alongside the `os.Logger` calls throughout the
/// recorder — `os_log`/`Logger` output wasn't visible via `log show` on the system that
/// reported the "device unavailable" bug, so this gives a plain-text fallback the user can
/// just attach a file for: `~/Library/Logs/Qreata/qreata.log`. Deliberately tiny: no
/// rotation, no levels — append-only, best-effort, never throws.
///
/// Lives in `Recorder` (not `QreataApp`) so both `SessionHandleLive` (QreataApp) and the
/// `*Live` recorders (this module — e.g. `ScreenTrackRecorderLive`) can call it; `QreataApp`
/// already depends on `Recorder`, not the other way around.
public enum FileLog {
    private static let queue = DispatchQueue(label: "ru.qreata.studio.filelog")
    private static let fileURL: URL = {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Qreata", isDirectory: true)
            .appendingPathComponent("qreata.log")
    }()

    /// `true` when running under a test runner — checked by whether `XCTest.framework`'s
    /// `XCTestCase` class is loaded into this process, which holds regardless of *how*
    /// the tests were launched (`ProcessInfo.environment["XCTestConfigurationFilePath"]`,
    /// the more commonly cited check, is set by Xcode's own test host but is NOT set by
    /// plain `swift test` — confirmed empirically: `swift test` runs `xctest` directly,
    /// with no such variable in its environment, so that check alone would have missed
    /// the exact case this guard exists for). `log(_:)` no-ops entirely when this is
    /// `true`: `RecordingSession`/`SessionHandleLive`/the `*Live` recorders all call
    /// `FileLog.log` unconditionally, including from code paths the test suite exercises
    /// directly (e.g. `RecordingSession.stop()`), so without this guard every `swift
    /// test` run was appending to the real `~/Library/Logs/Qreata/qreata.log` on the
    /// machine running the tests.
    private static let isRunningTests = NSClassFromString("XCTestCase") != nil

    /// Where a log line actually goes once `log(_:)` decides to write one. Defaults to
    /// appending to `fileURL`; overridable (e.g. to capture output in a test that
    /// specifically wants to exercise `FileLog` itself, bypassing `isRunningTests`'
    /// no-op). Not part of the public API surface — `log(_:)`'s signature is what every
    /// call site outside this file uses and stays unchanged.
    static var sink: (String) -> Void = defaultSink

    private static func defaultSink(_ line: String) {
        let directory = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            handle.seekToEndOfFile()
            handle.write(data)
        } else {
            try? data.write(to: fileURL)
        }
    }

    /// Appends `"<ISO8601 timestamp> | <message>\n"` via `sink`, unless `isRunningTests`.
    /// Serialized on a private queue (safe to call from any thread/task) and fails
    /// silently — a logging failure must never surface as a recording failure.
    public static func log(_ message: String) {
        guard !isRunningTests else { return }
        let line = "\(ISO8601DateFormatter().string(from: Date())) | \(message)\n"
        queue.async {
            sink(line)
        }
    }
}
