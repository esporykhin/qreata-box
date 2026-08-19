import Foundation

/// Search filtering for the library grid: pure list-narrowing logic with no AppKit/SwiftUI
/// dependency, so it's unit-testable on its own and reusable if the grid ever needs to
/// filter off the main thread.
public enum RecordingsLibraryModel {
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
