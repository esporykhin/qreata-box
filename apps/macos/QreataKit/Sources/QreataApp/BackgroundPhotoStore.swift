import AppKit
import EditModel
import Foundation

enum BackgroundPhotoStore {
    static let relativeDirectory = "assets/backgrounds"

    enum ImportError: LocalizedError {
        case unsupportedImage

        var errorDescription: String? {
            switch self {
            case .unsupportedImage:
                return QreataL10n.tr("effects.photoUnsupported")
            }
        }
    }

    /// Copies a user-selected image into the project package, so moving the project or
    /// deleting the original photo cannot break preview/export.
    static func importPhoto(from sourceURL: URL, into projectURL: URL,
                            fileManager: FileManager = .default) throws -> String {
        let accessing = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessing { sourceURL.stopAccessingSecurityScopedResource() } }

        guard NSImage(contentsOf: sourceURL) != nil else { throw ImportError.unsupportedImage }

        let directory = projectURL.appendingPathComponent(relativeDirectory, isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        let ext = sourceURL.pathExtension.lowercased()
        let base = sanitizedBaseName(sourceURL.deletingPathExtension().lastPathComponent)
        let suffix = String(UUID().uuidString.prefix(8)).lowercased()
        let filename = ext.isEmpty ? "\(base)-\(suffix)" : "\(base)-\(suffix).\(ext)"
        let destination = directory.appendingPathComponent(filename)
        try fileManager.copyItem(at: sourceURL, to: destination)
        return "\(relativeDirectory)/\(filename)"
    }

    /// Deletes only images managed inside `assets/backgrounds`. Legacy absolute paths and
    /// arbitrary relative references are never touched.
    static func removeManagedPhoto(_ reference: String?, from projectURL: URL,
                                   fileManager: FileManager = .default) throws {
        guard let reference,
              reference.hasPrefix(relativeDirectory + "/"),
              let resolved = BackgroundImageReference.resolve(reference, projectURL: projectURL)
        else { return }

        let managedDirectory = projectURL.appendingPathComponent(relativeDirectory, isDirectory: true)
            .standardizedFileURL.path + "/"
        guard resolved.isFileURL, resolved.standardizedFileURL.path.hasPrefix(managedDirectory) else { return }
        if fileManager.fileExists(atPath: resolved.path) {
            try fileManager.removeItem(at: resolved)
        }
    }

    private static func sanitizedBaseName(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let scalars = name.unicodeScalars.map { allowed.contains($0) ? Character(String($0)) : "-" }
        let value = String(scalars).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return value.isEmpty ? "background" : String(value.prefix(48))
    }
}
