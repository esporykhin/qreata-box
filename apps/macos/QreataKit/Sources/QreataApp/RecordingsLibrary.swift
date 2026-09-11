import EditModel
import Foundation
import Recorder

extension Notification.Name {
    /// Posted after the asynchronous startup recovery pass completes. Library screens
    /// refresh in place without coupling the recorder to a SwiftUI/MainActor model.
    static let qreataRecoveryDidFinish = Notification.Name("Qreata.recoveryDidFinish")
}

/// Provenance of a library item. Interrupted packages stay visible even when they could
/// not yet be repaired; this makes a failed recovery diagnosable instead of silently
/// losing the user's take.
public enum RecordingRecoveryState: Equatable, Sendable {
    case normal
    case recovered
    case interrupted
}

/// One row in the launcher's "Мои записи" list — a single `.qreataproj` folder found in
/// `RecorderViewModel.defaultProjectDirectory` (or an override, for tests).
public struct RecordingEntry: Equatable, Identifiable {
    public let id: URL
    public let url: URL
    /// The recording's display title: the manifest's `displayName` when the user has set
    /// one, otherwise `dateText` (the date-derived title below).
    public let title: String
    /// Recording length, read from `project.json`'s `durationSeconds` — `nil` when the
    /// manifest is missing or fails to decode (still shown in the list, just without a
    /// duration suffix).
    public let duration: Double?
    /// Human-readable localized date/time, e.g. "12 авг., 14:03" or
    /// "Aug 12, 2:03 PM" — derived from the project's
    /// folder-name timestamp (`yyyyMMdd-HHmmss.qreataproj`, see `RecorderViewModel
    /// .projectFileName`), falling back to the folder's own filesystem modification date
    /// for any project not named that way (e.g. hand-copied into the directory). This is
    /// always date-derived, independent of any user-chosen `title` — used as `title`'s
    /// fallback and shown alongside it in `subtitle`.
    public let dateText: String
    /// Total size of the project package's files, in bytes — `nil` when the package
    /// directory can't be enumerated (e.g. it was removed after this entry was built).
    public let fileSizeBytes: Int64?
    /// Whether this item was rebuilt from sealed chunks after an interrupted recording.
    public let recoveryState: RecordingRecoveryState

    public init(url: URL, title: String, duration: Double?, dateText: String, fileSizeBytes: Int64? = nil,
                recoveryState: RecordingRecoveryState = .normal) {
        self.id = url
        self.url = url
        self.title = title
        self.duration = duration
        self.dateText = dateText
        self.fileSizeBytes = fileSizeBytes
        self.recoveryState = recoveryState
    }

    /// A localized "date · size" string for the library grid's card subtitle — the size segment is
    /// omitted (leaving just `dateText`) when `fileSizeBytes` is unavailable.
    public var subtitle: String {
        guard let fileSizeBytes else { return dateText }
        return "\(dateText) · \(RecordingsLibrary.formattedFileSize(fileSizeBytes))"
    }

    /// Localized status shown on a recovered/interrupted card. The key boundary stays in
    /// the app target; adding another language only requires resource entries.
    public var recoveryBadge: String? {
        switch recoveryState {
        case .normal: return nil
        case .recovered: return QreataL10n.tr("library.recovered")
        case .interrupted: return QreataL10n.tr("library.interrupted")
        }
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
            let manifest = readManifest(at: item.url, fileManager: fileManager)
            let dateText = formattedTitle(for: item.date)
            let trimmedDisplayName = manifest?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = (trimmedDisplayName?.isEmpty == false) ? trimmedDisplayName! : dateText
            // Rebuilt from the caller's own `directory`, not `item.url` as returned by
            // `contentsOfDirectory` — the latter resolves symlinks (`/var` -> `/private/var`
            // on macOS) and, since `appendingPathComponent` consults the filesystem and the
            // package is an actual directory, ends up flagged `isDirectory` (a trailing
            // slash in `absoluteString`). `isDirectory: false` here skips that filesystem
            // check, so a caller comparing an entry's `url` against one it built itself
            // (e.g. `directory.appendingPathComponent(name)`) sees two URLs that are `==`,
            // not just two URLs that happen to name the same file.
            let entryURL = URL(fileURLWithPath: directory.appendingPathComponent(item.url.lastPathComponent).path,
                               isDirectory: false)
            let recoveryState: RecordingRecoveryState = {
                guard let journalData = fileManager.contents(atPath: item.url.appendingPathComponent("recording.json").path),
                      let journal = try? JSONDecoder().decode(RecordingJournal.self, from: journalData)
                else {
                    // Keep a damaged journal visible as an interrupted item. A corrupt
                    // sidecar is a recovery diagnostic, not a reason to make the package
                    // look like an ordinary completed recording.
                    return fileManager.fileExists(atPath: item.url.appendingPathComponent("recording.json").path)
                        ? .interrupted : .normal
                }
                switch journal.lifecycle {
                case .recovered: return .recovered
                case .recording, .paused, .finalizing, .failed: return .interrupted
                case .finalized: return .normal
                }
            }()
            return RecordingEntry(url: entryURL,
                                  title: title,
                                  duration: manifest?.durationSeconds,
                                  dateText: dateText,
                                  fileSizeBytes: packageSize(at: item.url, fileManager: fileManager),
                                  recoveryState: recoveryState)
        }
    }

    /// The display title for a single project, without listing its containing directory —
    /// used by the editor screen's top bar (`MainTopBar`), which only ever has the one
    /// project URL it's currently showing on hand. Same precedence as `allEntries`'
    /// per-entry `title`: the manifest's `displayName` when set, otherwise the
    /// date-derived title. Falls back to the project folder's own name when neither the
    /// manifest nor a derivable date is available (e.g. a hand-copied or corrupt package).
    public static func displayTitle(for projectURL: URL, fileManager: FileManager = .default) -> String {
        let manifest = readManifest(at: projectURL, fileManager: fileManager)
        let trimmedDisplayName = manifest?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedDisplayName, !trimmedDisplayName.isEmpty {
            return trimmedDisplayName
        }
        return formattedTitle(for: sortDate(for: projectURL, fileManager: fileManager))
    }

    /// Sets `project.json`'s `displayName` to `name`, trimmed of surrounding whitespace.
    /// Throws `CocoaError(.fileWriteInvalidFileName)` if the trimmed name is empty, or if
    /// `project.json` can't be read/decoded/written — renaming an unreadable manifest isn't
    /// something the caller can meaningfully recover from, so this doesn't special-case it.
    public static func rename(_ projectURL: URL, to name: String, fileManager: FileManager = .default) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CocoaError(.fileWriteInvalidFileName) }

        let manifestURL = projectURL.appendingPathComponent("project.json")
        guard let data = fileManager.contents(atPath: manifestURL.path),
              var manifest = try? JSONDecoder().decode(ProjectManifest.self, from: data)
        else { throw CocoaError(.fileWriteInvalidFileName) }

        manifest.displayName = trimmed
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let encoded = try encoder.encode(manifest)
        try encoded.write(to: manifestURL, options: .atomic)
    }

    /// Moves a recording package to the macOS Trash, where it can be recovered in Finder.
    /// Only project packages are accepted so a future caller cannot accidentally send an
    /// unrelated path to the Trash through this convenience API.
    public static func moveToTrash(_ projectURL: URL, fileManager: FileManager = .default) throws {
        try validateProjectURL(projectURL)
        try fileManager.trashItem(at: projectURL, resultingItemURL: nil)
    }

    /// Permanently deletes a project package and therefore releases its disk space
    /// immediately. The UI always confirms this irreversible path separately from Trash.
    public static func deletePermanently(_ projectURL: URL, fileManager: FileManager = .default) throws {
        try validateProjectURL(projectURL)
        try fileManager.removeItem(at: projectURL)
    }

    private static func validateProjectURL(_ projectURL: URL) throws {
        guard projectURL.pathExtension == "qreataproj" else { throw CocoaError(.fileNoSuchFile) }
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
        // Collision-proof names append a short UUID after the sortable timestamp.
        // Legacy names are exactly 15 characters and continue to parse unchanged.
        nameFormatter.date(from: String(name.prefix(15)))
    }

    /// Uses localized templates rather than a fixed format so the month name and hour
    /// cycle follow the language selected inside Qreata. Date and time are formatted
    /// separately to keep the compact card punctuation consistent in every language.
    static func formattedTitle(
        for date: Date,
        locale: Locale = AppSettings().appLanguage.locale ?? Locale.current,
        timeZone: TimeZone = .current
    ) -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.locale = locale
        dateFormatter.timeZone = timeZone
        dateFormatter.setLocalizedDateFormatFromTemplate("dMMM")

        let timeFormatter = DateFormatter()
        timeFormatter.locale = locale
        timeFormatter.timeZone = timeZone
        timeFormatter.setLocalizedDateFormatFromTemplate("jmm")

        return "\(dateFormatter.string(from: date)), \(timeFormatter.string(from: date))"
    }

    private static func readManifest(at projectURL: URL, fileManager: FileManager) -> ProjectManifest? {
        let manifestURL = projectURL.appendingPathComponent("project.json")
        guard let data = fileManager.contents(atPath: manifestURL.path) else { return nil }
        return try? JSONDecoder().decode(ProjectManifest.self, from: data)
    }

    /// Sums the on-disk size of every regular file inside the project package, including
    /// nested project-owned assets such as imported background photos.
    /// `.totalFileAllocatedSizeKey` (actual disk blocks used) is preferred over
    /// `.fileSizeKey` (logical byte count) since it's what Finder shows; falls back to
    /// `.fileSizeKey` when the allocated-size key isn't available for a given file.
    private static func packageSize(at projectURL: URL, fileManager: FileManager) -> Int64? {
        guard let enumerator = fileManager.enumerator(
            at: projectURL,
            includingPropertiesForKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return nil }

        var total: Int64 = 0
        for case let item as URL in enumerator {
            guard let values = try? item.resourceValues(forKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]),
                  values.isRegularFile == true
            else { continue }
            let size = values.totalFileAllocatedSize ?? values.fileSize ?? 0
            total += Int64(size)
        }
        return total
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

    /// "512 КБ" / "1,5 МБ" / "2,4 ГБ" — Russian-locale decimal comma, formatted manually
    /// (rather than via `ByteCountFormatter`/locale-aware `%f`) so the output is stable
    /// across machines regardless of the process's system locale. Units are decimal
    /// (1 МБ = 1,000,000 bytes, matching macOS Finder's own file-size display), not
    /// binary/IEC — `1_500_000` bytes is "1,5 МБ", not "1,4 МБ".
    public static func formattedFileSize(_ bytes: Int64) -> String {
        let kb = 1_000.0
        let mb = 1_000_000.0
        let gb = 1_000_000_000.0
        let value = Double(bytes)

        if value < mb {
            return QreataL10n.format("library.sizeKB", Int((value / kb).rounded()))
        }
        if value < gb {
            return QreataL10n.format("library.sizeMB", value / mb)
        }
        return QreataL10n.format("library.sizeGB", value / gb)
    }
}
