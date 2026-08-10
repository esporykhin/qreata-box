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

    /// Appends `"<ISO8601 timestamp> | <message>\n"` to the log file. Serialized on a
    /// private queue (safe to call from any thread/task) and fails silently — a logging
    /// failure must never surface as a recording failure.
    public static func log(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) | \(message)\n"
        queue.async {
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
    }
}
