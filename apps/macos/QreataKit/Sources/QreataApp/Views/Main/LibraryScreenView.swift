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
    @State private var pendingDeletion: [RecordingEntry] = []
    @State private var isSelecting = false
    @State private var selectedEntryIDs: Set<RecordingEntry.ID> = []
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
            LibraryDashboardView(statistics: RecordingsLibraryModel.statistics(for: entries))
            searchField
            if isSelecting {
                LibrarySelectionToolbar(
                    selectedCount: selectedEntryIDs.count,
                    totalCount: entries.count,
                    onSelectAll: { selectedEntryIDs = Set(entries.map(\.id)) },
                    onClear: { selectedEntryIDs.removeAll() },
                    onDelete: requestSelectedDeletion
                )
            }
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
        .onReceive(NotificationCenter.default.publisher(for: .qreataRecoveryDidFinish)
            .receive(on: RunLoop.main)) { _ in
                reload()
            }
        .confirmationDialog(deletionTitle, isPresented: deletionIsPresented,
                            titleVisibility: .visible) {
            Button(permanentDeletionLabel, role: .destructive) {
                deletePendingEntries(permanently: true)
            }
            Button(QreataL10n.tr("library.moveToTrash"), role: .destructive) {
                deletePendingEntries(permanently: false)
            }
        } message: {
            Text(deletionMessage)
        }
        .alert(QreataL10n.tr("library.deleteError"), isPresented: errorIsPresented) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var header: some View {
        HStack {
            Text(QreataL10n.tr("library.myRecordings"))
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.Light.textPrimary)
            Spacer()
            if !entries.isEmpty {
                Button(isSelecting ? QreataL10n.tr("library.done") : QreataL10n.tr("library.select")) {
                    isSelecting.toggle()
                    if !isSelecting { selectedEntryIDs.removeAll() }
                }
                .buttonStyle(.qreataCompact)
            }
        }
            .padding(.horizontal, Theme.Spacing.lg)
            .padding(.top, Theme.Spacing.lg)
            .padding(.bottom, Theme.Spacing.md)
    }

    private var searchField: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(QreataL10n.tr("library.search"), text: $query)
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
            Text(QreataL10n.tr("library.noResults"))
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
            Text(QreataL10n.tr("library.noRecordings"))
                .font(.system(size: 15, weight: .medium))
            Text(QreataL10n.tr("library.recordFirstHint"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Button(QreataL10n.tr("library.recordFirst"), action: onRecordNew)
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
            onDelete: { pendingDeletion = [entry] },
            isSelecting: isSelecting,
            isSelected: selectedEntryIDs.contains(entry.id),
            onToggleSelection: { toggleSelection(entry.id) }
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
            get: { !pendingDeletion.isEmpty },
            set: { if !$0 { pendingDeletion.removeAll() } }
        )
    }

    private func reload() {
        entries = RecordingsLibrary.allEntries(in: directoryProvider())
        selectedEntryIDs.formIntersection(Set(entries.map(\.id)))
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

    private func delete(_ entries: [RecordingEntry], permanently: Bool) {
        do {
            for entry in entries {
                if permanently {
                    try RecordingsLibrary.deletePermanently(entry.url)
                } else {
                    try RecordingsLibrary.moveToTrash(entry.url)
                }
            }
            reload()
        } catch {
            reload()
            errorMessage = error.localizedDescription
        }
    }

    private func requestSelectedDeletion() {
        pendingDeletion = RecordingsLibraryModel.selectedEntries(in: entries, ids: selectedEntryIDs)
    }

    private func deletePendingEntries(permanently: Bool) {
        let targets = pendingDeletion
        pendingDeletion.removeAll()
        selectedEntryIDs.removeAll()
        isSelecting = false
        delete(targets, permanently: permanently)
    }

    private func toggleSelection(_ id: RecordingEntry.ID) {
        if selectedEntryIDs.contains(id) {
            selectedEntryIDs.remove(id)
        } else {
            selectedEntryIDs.insert(id)
        }
    }

    private var deletionTitle: String {
        pendingDeletion.count == 1
            ? QreataL10n.tr("library.deleteQuestion")
            : QreataL10n.format("library.deleteManyQuestion", pendingDeletion.count)
    }

    private var pendingDeletionSize: Int64 {
        pendingDeletion.compactMap(\.fileSizeBytes).reduce(0, +)
    }

    private var permanentDeletionLabel: String {
        QreataL10n.format("library.deletePermanentlyAndFree", RecordingsLibrary.formattedFileSize(pendingDeletionSize))
    }

    private var deletionMessage: String {
        QreataL10n.tr("library.permanentDeleteHint")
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
