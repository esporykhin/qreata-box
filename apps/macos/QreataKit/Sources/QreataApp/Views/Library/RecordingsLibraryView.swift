import AppKit
import SwiftUI

/// Full recordings browser. It owns only its short-lived list state; project discovery and
/// deletion remain in `RecordingsLibrary` so they stay independently testable.
struct RecordingsLibraryView: View {
    let directory: URL
    let onOpen: (URL) -> Void

    @State private var entries: [RecordingEntry] = []
    @State private var pendingDeletion: RecordingEntry?
    @State private var errorMessage: String?

    var body: some View {
        libraryContent
        .frame(minWidth: 560, minHeight: 380)
        .navigationTitle("Мои записи")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: reload) {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Обновить список")
            }
        }
        .onAppear(perform: reload)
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

    @ViewBuilder
    private var libraryContent: some View {
        if entries.isEmpty {
            VStack(spacing: Theme.Spacing.sm) {
                Image(systemName: "video")
                    .font(.system(size: 28))
                    .foregroundStyle(.secondary)
                Text("Записей пока нет")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(entries) { entry in
                recordingRow(entry)
            }
            .listStyle(.inset)
        }
    }

    private func recordingRow(_ entry: RecordingEntry) -> some View {
        RecordingRow(entry: entry,
                     onOpen: { onOpen(entry.url) },
                     onDelete: { pendingDeletion = entry })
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
        entries = RecordingsLibrary.allEntries(in: directory)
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

private struct RecordingRow: View {
    let entry: RecordingEntry
    let onOpen: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            Image(systemName: "video")
                .foregroundStyle(Theme.accent)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title)
                    .font(.system(size: 14, weight: .medium))
                if let duration = entry.duration {
                    Text(RecordingsLibrary.formattedDuration(duration))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Button(action: onOpen) {
                Image(systemName: "pencil")
            }
            .buttonStyle(.borderless)
            .help("Открыть в редакторе")

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Переместить в корзину")
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .padding(.vertical, 3)
    }
}
