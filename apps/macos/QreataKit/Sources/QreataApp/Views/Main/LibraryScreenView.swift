import AppKit
import SwiftUI

/// The main window's library screen: header + search field over the recordings grid.
/// Content extracted from the old standalone `RecordingsLibraryView` (now deleted) — this
/// view owns the same short-lived list state, but renders in-content chrome («Мои записи»
/// title + search field) instead of a `navigationTitle`/`.toolbar`, since the single main
/// window has no native window toolbar.
struct LibraryScreenView: View {
    let directoryProvider: () -> URL
    /// Bumped by `AppDelegate` when the recordings directory changes in Settings. The view
    /// reloads its entries on every change — no window re-show, no focus stealing, unlike
    /// the old `RecordingsLibraryWindowController.show()` re-show dance this replaces.
    let refreshToken: Int
    let onOpen: (URL) -> Void
    let onRecordNew: () -> Void

    @State private var entries: [RecordingEntry] = []
    @State private var query: String = ""
    @State private var pendingDeletion: RecordingEntry?
    @State private var errorMessage: String?
    /// Bumped every `reload()` (initial load, directory change, refresh, app-activation) to
    /// replay the grid's staggered entrance animation. Search filtering never touches this,
    /// so typing in the search field does not re-trigger the entrance.
    @State private var entranceGeneration = 0
    @FocusState private var searchFieldFocused: Bool

    private let columns = [
        GridItem(.adaptive(minimum: 224, maximum: 280), spacing: Theme.Spacing.md)
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            searchField
            Divider().overlay(Theme.hairline)
            gridOrEmptyState
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.editorBackground)
        .onAppear(perform: reload)
        .onChange(of: refreshToken) { _, _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            reload()
        }
        .confirmationDialog("Удалить запись?", isPresented: deletionIsPresented,
                            titleVisibility: .visible) {
            Button("Переместить в корзину", role: .destructive) {
                deletePendingEntry()
            }
        } message: {
            Text("\(pendingDeletion?.title ?? "Эту запись") можно будет восстановить из корзины Finder.")
        }
        .alert("Не удалось удалить запись", isPresented: errorIsPresented) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var header: some View {
        Text("Мои записи")
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.Spacing.lg)
            .padding(.top, Theme.Spacing.lg)
            .padding(.bottom, Theme.Spacing.md)
    }

    private var searchField: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Поиск", text: $query)
                .textFieldStyle(.plain)
                .focused($searchFieldFocused)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.sm)
        .background(Theme.elevatedSurface)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Theme.accent.opacity(searchFieldFocused ? 0.6 : 0), lineWidth: 1.5)
        )
        .animation(.easeOut(duration: 0.15), value: searchFieldFocused)
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.bottom, Theme.Spacing.md)
    }

    @ViewBuilder
    private var gridOrEmptyState: some View {
        if entries.isEmpty {
            emptyLibraryState
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if visibleEntries.isEmpty {
            Text("Ничего не нашлось")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVGrid(columns: columns, spacing: Theme.Spacing.md) {
                    ForEach(Array(visibleEntries.enumerated()), id: \.element.id) { index, entry in
                        recordingCard(entry, index: index)
                    }
                }
                .padding(Theme.Spacing.lg)
            }
        }
    }

    private var emptyLibraryState: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "video.badge.plus")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("Записей пока нет")
                .font(.system(size: 15, weight: .medium))
            Text("Нажмите, чтобы записать первое видео")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Button("Записать первое видео", action: onRecordNew)
                .buttonStyle(.qreataRecord)
                .fixedSize()
                .padding(.top, Theme.Spacing.sm)
        }
    }

    private var visibleEntries: [RecordingEntry] {
        RecordingsLibraryModel.filtered(entries, query: query)
    }

    private func recordingCard(_ entry: RecordingEntry, index: Int) -> some View {
        RecordingCardView(
            entry: entry,
            onOpen: { onOpen(entry.url) },
            onRename: { newName in rename(entry, to: newName) },
            onRevealInFinder: { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) },
            onDelete: { pendingDeletion = entry }
        )
        .modifier(GridEntranceModifier(index: index, generation: entranceGeneration))
    }

    private var errorIsPresented: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }

    private var deletionIsPresented: Binding<Bool> {
        Binding(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }
        )
    }

    private func reload() {
        entries = RecordingsLibrary.allEntries(in: directoryProvider())
        entranceGeneration += 1
    }

    private func rename(_ entry: RecordingEntry, to newName: String) {
        do {
            try RecordingsLibrary.rename(entry.url, to: newName)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete(_ entry: RecordingEntry) {
        do {
            try RecordingsLibrary.moveToTrash(entry.url)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deletePendingEntry() {
        guard let entry = pendingDeletion else { return }
        pendingDeletion = nil
        delete(entry)
    }
}

/// Fade/slide-in for a grid cell, staggered by `index` (capped at the first 8 cards, 0.03s
/// steps). Replays whenever `generation` changes (i.e. on `reload()`) but not merely because
/// the view re-renders — search filtering never bumps `generation`, so typing doesn't
/// re-trigger the entrance for cards that stay on screen.
private struct GridEntranceModifier: ViewModifier {
    let index: Int
    let generation: Int

    @State private var appeared = false
    @State private var lastGeneration = -1

    func body(content: Content) -> some View {
        content
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 6)
            .onAppear { trigger() }
            .onChange(of: generation) { _, _ in trigger() }
    }

    private func trigger() {
        guard generation != lastGeneration else { return }
        lastGeneration = generation
        appeared = false
        let delay = Double(min(index, 7)) * 0.03
        withAnimation(.easeOut(duration: 0.2).delay(delay)) {
            appeared = true
        }
    }
}
