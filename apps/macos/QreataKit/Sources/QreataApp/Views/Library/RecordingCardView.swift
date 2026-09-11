import AppKit
import SwiftUI

/// One tile in the recordings grid: cached/async thumbnail, duration badge, editable
/// title, «date · size» subtitle. Pure presentation — every action is a callback owned by
/// `LibraryScreenView`.
struct RecordingCardView: View {
    let entry: RecordingEntry
    let onOpen: () -> Void
    let onRename: (String) -> Void
    let onRevealInFinder: () -> Void
    let onDelete: () -> Void
    let isSelecting: Bool
    let isSelected: Bool
    let onToggleSelection: () -> Void

    @State private var thumbnail: CGImage?
    @State private var isRenaming = false
    @State private var draftTitle = ""
    @State private var isHovering = false
    @FocusState private var titleFieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            thumbnailView
            titleView
            Text(entry.subtitle)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .opacity(isHovering ? 0.94 : 1)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
        .task(id: entry.url) {
            thumbnail = await RecordingThumbnails.generate(for: entry.url)
        }
        .contextMenu {
            Button(QreataL10n.tr("library.openInEditor"), action: onOpen)
            Button(QreataL10n.tr("library.rename"), action: startRenaming)
            Button(QreataL10n.tr("library.showInFinder"), action: onRevealInFinder)
            Divider()
            Button(QreataL10n.tr("library.moveToTrash"), role: .destructive, action: onDelete)
        }
    }

    private var thumbnailView: some View {
        GeometryReader { proxy in
            ZStack {
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .fill(Theme.Light.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                            .strokeBorder(Theme.Light.line, lineWidth: 1)
                    )

                if let thumbnail {
                    Image(decorative: thumbnail, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                } else {
                    Image(systemName: "video")
                        .font(.system(size: 24))
                        .foregroundStyle(.secondary)
                }

                if let duration = entry.duration {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Text(RecordingsLibrary.formattedDuration(duration))
                                .font(.system(size: 11, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .padding(8)
                        }
                    }
                    .background(
                        LinearGradient(colors: [.clear, .black.opacity(0.52)],
                                       startPoint: .center, endPoint: .bottom)
                    )
                }

                if let badge = entry.recoveryBadge {
                    VStack {
                        HStack {
                            Text(badge)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(Color.white.opacity(0.92)))
                                .foregroundStyle(Theme.Light.textPrimary)
                            Spacer()
                        }
                        Spacer()
                    }
                    .padding(7)
                }

                VStack {
                    HStack {
                        if isSelecting {
                            Button(action: onToggleSelection) {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 19, weight: .semibold))
                                    .foregroundStyle(isSelected ? Theme.accent : Theme.Light.textMuted)
                                    .frame(width: 30, height: 30)
                                    .background(Theme.Light.surface.opacity(0.94))
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .pointingCursor()
                        }
                        Spacer()
                        if isHovering && !isSelecting {
                            Button(action: onDelete) {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.qreataDestructiveIcon)
                            .help(QreataL10n.tr("library.deleteRecording"))
                        }
                    }
                    Spacer()
                }
                .padding(7)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .aspectRatio(16.0 / 10.0, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .onTapGesture { isSelecting ? onToggleSelection() : onOpen() }
        .pointingCursor()
    }

    @ViewBuilder
    private var titleView: some View {
        if isRenaming {
            TextField(QreataL10n.tr("library.name"), text: $draftTitle)
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .focused($titleFieldFocused)
                .onSubmit {
                    commitRename()
                }
                .onExitCommand {
                    isRenaming = false
                }
        } else {
            Text(entry.title)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .onTapGesture(count: 2, perform: startRenaming)
        }
    }

    private func startRenaming() {
        draftTitle = entry.title
        isRenaming = true
        titleFieldFocused = true
    }

    private func commitRename() {
        isRenaming = false
        let trimmed = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != entry.title else { return }
        onRename(trimmed)
    }
}
