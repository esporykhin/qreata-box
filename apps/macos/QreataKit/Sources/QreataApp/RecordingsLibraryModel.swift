import Foundation

/// Search filtering for the library grid: pure list-narrowing logic with no AppKit/SwiftUI
/// dependency, so it's unit-testable on its own and reusable if the grid ever needs to
/// filter off the main thread.
public enum RecordingsLibraryModel {
    public static func statistics(for entries: [RecordingEntry]) -> LibraryStatistics {
        LibraryStatistics(
            recordingCount: entries.count,
            totalSizeBytes: entries.compactMap(\.fileSizeBytes).reduce(0, +),
            totalDurationSeconds: entries.compactMap(\.duration).reduce(0, +)
        )
    }

    public static func selectedEntries(in entries: [RecordingEntry], ids: Set<RecordingEntry.ID>)
        -> [RecordingEntry] {
        entries.filter { ids.contains($0.id) }
    }

    /// Bulk actions are limited to the current search results, including when the
    /// query changed after selection. Hidden projects must never be deleted by accident.
    public static func selectedVisibleEntries(in entries: [RecordingEntry], query: String,
                                              ids: Set<RecordingEntry.ID>) -> [RecordingEntry] {
        selectedEntries(in: filtered(entries, query: query), ids: ids)
    }

    /// Returns the entries in `entries` whose `title` or `dateText` contains `query`, using
    /// a case- and diacritic-insensitive substring match against the recorder's Russian
    /// locale. A blank (or whitespace-only) `query` returns every entry unfiltered — an
    /// empty search field means "show everything", not "match nothing".
    public static func filtered(_ entries: [RecordingEntry], query: String) -> [RecordingEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return entries }

        let locale = Locale(identifier: "ru_RU")
        return entries.filter { entry in
            entry.title.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive], locale: locale) != nil ||
            entry.dateText.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive], locale: locale) != nil
        }
    }
}
