import Foundation

/// Deterministic sibling filename for an automatically restarted track. Kept in Recorder
/// so live recorders and recovery diagnostics share exactly the same naming rule.
public enum RecordingContinuation {
    public static func continuationURL(for originalURL: URL, attempt: Int) -> URL {
        let safeAttempt = max(1, attempt)
        let base = originalURL.deletingPathExtension().lastPathComponent
        let ext = originalURL.pathExtension
        let stem = "\(base)-continued-\(safeAttempt)"
        let filename = ext.isEmpty ? stem : "\(stem).\(ext)"
        return originalURL.deletingLastPathComponent().appendingPathComponent(filename)
    }
}
