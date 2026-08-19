import EditModel
import Foundation

/// One row in the launcher's "Мои записи" list — a single `.qreataproj` folder found in
/// `RecorderViewModel.defaultProjectDirectory` (or an override, for tests).
public struct RecordingEntry: Equatable, Identifiable {
    public let id: URL
    public let url: URL
    /// Human-readable Russian date/time, e.g. "12 авг, 14:03" — derived from the project's
    /// folder-name timestamp (`yyyyMMdd-HHmmss.qreataproj`, see `RecorderViewModel
    /// .projectFileName`), falling back to the folder's own filesystem modification date
    /// for any project not named that way (e.g. hand-copied into the directory).
    public let title: String
    /// Recording length, read from `project.json`'s `durationSeconds` — `nil` when the
    /// manifest is missing or fails to decode (still shown in the list, just without a
    /// duration suffix).
    public let duration: Double?

    public init(url: URL, title: String, duration: Double?) {
        self.id = url
        self.url = url
        self.title = title
        self.duration = duration
    }
}

/// Pure list-building logic behind the launcher's "Мои записи" popover: scans a directory
/// for `.qreataproj` packages and returns the most recent ones, newest first. No AppKit/
/// SwiftUI here — `entries(in:fileManager:)` is a plain function over `FileManager` so it's
/// unit-testable against a real temp directory without touching `~/Movies/Qreata` itself.
public enum RecordingsLibrary {
    /// The footer list only ever shows this many — see spec item 2 ("8 most recent").
    public static let displayLimit = 8

    /// Returns up to `displayLimit` `.qreataproj` entries directly inside `directory`,
    /// newest first. This is the compact launcher-menu variant; the library window uses
    /// `allEntries(in:fileManager:)` instead.
    /// Returns `[]` for a missing or empty directory — never throws, since "no recordings
    /// yet" is a normal, expected state for the footer's empty-state row.
    public static func entries(in directory: URL, fileManager: FileManager = .default) -> [RecordingEntry] {
        Array(allEntries(in: directory, fileManager: fileManager).prefix(displayLimit))
    }

    /// Returns every `.qreataproj` package directly inside `directory`, newest first.
    /// The directory is deliberately not traversed recursively: each package is one
    /// recording, and inspecting its media files would waste work every time the library
    /// is refreshed.
    public static func allEntries(in directory: URL, fileManager: FileManager = .default) -> [RecordingEntry] {
        guard let items = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        let projects = items.filter { $0.pathExtension == "qreataproj" }
        let dated = projects.map { url in (url: url, date: sortDate(for: url, fileManager: fileManager)) }
        let sorted = dated.sorted { $0.date > $1.date }

        return sorted.map { item in
            RecordingEntry(url: item.url,
                           title: formattedTitle(for: item.date),
                           duration: readDuration(at: item.url, fileManager: fileManager))
        }
    }

    /// Moves a recording package to the macOS Trash, where it can be recovered in Finder.
    /// Only project packages are accepted so a future caller cannot accidentally send an
    /// unrelated path to the Trash through this convenience API.
    public static func moveToTrash(_ projectURL: URL, fileManager: FileManager = .default) throws {
        guard projectURL.pathExtension == "qreataproj" else {
            throw CocoaError(.fileNoSuchFile)
        }
        try fileManager.trashItem(at: projectURL, resultingItemURL: nil)
    }

    /// Newest-first sort key: the timestamp encoded in the folder name when it matches the
    /// recorder's own naming scheme (`yyyyMMdd-HHmmss.qreataproj`), otherwise the folder's
    /// filesystem modification date.
    private static func sortDate(for url: URL, fileManager: FileManager) -> Date {
        if let encoded = date(fromProjectName: url.deletingPathExtension().lastPathComponent) {
            return encoded
        }
        let attributes = try? fileManager.attributesOfItem(atPath: url.path)
        return (attributes?[.modificationDate] as? Date) ?? .distantPast
    }

    private static let nameFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.timeZone = TimeZone.current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    private static func date(fromProjectName name: String) -> Date? {
        nameFormatter.date(from: name)
    }

    private static let titleFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "d MMM, HH:mm"
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.timeZone = TimeZone.current
        return formatter
    }()

    private static func formattedTitle(for date: Date) -> String {
        titleFormatter.string(from: date)
    }

    private static func readDuration(at projectURL: URL, fileManager: FileManager) -> Double? {
        let manifestURL = projectURL.appendingPathComponent("project.json")
        guard let data = fileManager.contents(atPath: manifestURL.path),
              let manifest = try? JSONDecoder().decode(ProjectManifest.self, from: data)
        else { return nil }
        return manifest.durationSeconds
    }

    /// "3:45" / "1:02:03" — `nil` duration (unreadable manifest) renders as no suffix at
    /// the call site, not "0:00".
    public static func formattedDuration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }
}
