import Foundation

/// Resolves the persisted background-image reference used by both preview and export.
/// New projects store a path relative to the `.qreataproj` package, while absolute file
/// URLs and HTTP(S) URLs remain supported for older edit states.
public enum BackgroundImageReference {
    public static func resolve(_ rawValue: String?, projectURL: URL) -> URL? {
        guard let rawValue else { return nil }
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }

        if value.hasPrefix("/") {
            return URL(fileURLWithPath: value).standardizedFileURL
        }
        if let absolute = URL(string: value), absolute.scheme != nil {
            return absolute
        }

        let root = projectURL.standardizedFileURL
        let resolved = root.appendingPathComponent(value).standardizedFileURL
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard resolved.path.hasPrefix(rootPath) else { return nil }
        return resolved
    }
}
