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
    /// Entry ids that have already played their grid-entrance animation. Lives on this
    /// view (not the per-cell modifier), so a card that's unmounted/remounted by search
    /// filtering — type then backspace — finds its id already here and appears instantly
    /// instead of replaying the stagger. Cleared only in `reload()` (initial load, directory
    /// change, refresh token, app-activation), never by `query` changes.
    @State private var animatedEntryIDs: Set<RecordingEntry.ID> = []
    @FocusState private var searchFieldFocused: Bool

    private let columns = [
        GridItem(.adaptive(minimum: 224, maximum: 280), spacing: Theme.Spacing.md)
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            searchField
            Divider().overlay(Theme.Light.line)
            gridOrEmptyState
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Light.background)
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
            .foregroundStyle(Theme.Light.textPrimary)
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
        .background(Theme.Light.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous)
                .strokeBorder(searchFieldFocused ? Theme.accent.opacity(0.6) : Theme.Light.line, lineWidth: 1.5)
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
        .modifier(GridEntranceModifier(
            index: index,
            alreadyAnimated: animatedEntryIDs.contains(entry.id),
            onAnimate: { animatedEntryIDs.insert(entry.id) }
        ))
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
        animatedEntryIDs.removeAll()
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
/// steps). `alreadyAnimated` is looked up from `LibraryScreenView.animatedEntryIDs` — a set
/// that lives on the parent, not on this modifier's own `@State` — so a card unmounted and
/// remounted by search filtering (type then backspace) finds its id already recorded and
/// appears instantly instead of replaying the stagger. `onAnimate` records the id the first
/// time a card actually plays the entrance.
private struct GridEntranceModifier: ViewModifier {
    let index: Int
    let alreadyAnimated: Bool
    let onAnimate: () -> Void

    @State private var appeared = false

    func body(content: Content) -> some View {
        content
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 6)
            .onAppear {
                guard !alreadyAnimated else {
                    appeared = true
                    return
                }
                onAnimate()
                let delay = Double(min(index, 7)) * 0.03
                withAnimation(.easeOut(duration: 0.2).delay(delay)) {
                    appeared = true
                }
            }
    }
}
