import AVFoundation
import CoreImage
import EditModel
import MediaEffects
import Recorder
import ScreenCaptureKit
import SwiftUI

/// Capture-time protection settings. Editor regions are manipulated inline.
struct PrivacyRegionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var regions: [PrivacyRegion]
    let loadImage: () async throws -> CGImage
    let onSave: ([PrivacyRegion]) -> Void
    var onCancel: (() -> Void)? = nil
    @State private var sourceImage: CGImage?
    @State private var preview: CGImage?
    @State private var selectedID: String?
    @State private var drawing: CGRect?
    @State private var error: String?
    @State private var refreshing = false
    @State private var originalRect: PrivacyRegion?
    @State private var addingRegion = true
    private let context = CIContext(options: [.cacheIntermediates: false])

    private var selectedIndex: Int? { regions.firstIndex { $0.id == selectedID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(QreataL10n.tr("privacy.title"), systemImage: "eye.slash")
                    .font(.title2.bold())
                Spacer()
                Button(QreataL10n.tr("privacy.refresh")) { Task { await refresh() } }
                    .disabled(refreshing)
            }
            Text(QreataL10n.tr("privacy.recordingHint"))
                .font(.callout).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 18) {
                canvas.frame(width: 650, height: 400)
                controls.frame(width: 240, height: 400, alignment: .top)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                Text(QreataL10n.tr("privacy.drawHint")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(QreataL10n.tr("privacy.cancel")) { if let onCancel { onCancel() } else { dismiss() } }.keyboardShortcut(.cancelAction)
                Button(QreataL10n.tr("privacy.save")) { onSave(regions); dismiss() }
                    .buttonStyle(.borderedProminent).tint(Theme.accent).keyboardShortcut(.defaultAction)
                    .disabled(sourceImage == nil)
            }
        }
        .padding(22).background(Theme.Light.surface).foregroundStyle(Theme.Light.textPrimary)
        .task { selectedID = regions.first?.id; await refresh() }
        .onChange(of: regions) { _, _ in renderPreview() }
        .onChange(of: selectedID) { _, _ in renderPreview() }
    }

    private var canvas: some View {
        GeometryReader { proxy in
            if let image = preview ?? sourceImage {
                let scale = min(proxy.size.width / CGFloat(image.width), proxy.size.height / CGFloat(image.height))
                let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
                ZStack(alignment: .topLeading) {
                    Image(decorative: image, scale: 1).resizable().frame(width: size.width, height: size.height)
                    Color.clear.contentShape(Rectangle()).gesture(drawGesture(size: size))
                    ForEach(regions) { region in
                        let rect = CGRect(x: region.x * size.width, y: region.y * size.height,
                                          width: region.width * size.width, height: region.height * size.height)
                        Rectangle().fill(Color.white.opacity(0.001))
                            .overlay(Rectangle().stroke(selectedID == region.id ? Theme.accent : .white,
                                           style: StrokeStyle(lineWidth: 2, dash: [5, 3])))
                            .frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY)
                            .onTapGesture { selectedID = region.id }
                            .gesture(moveGesture(region: region, size: size, resize: false))
                            .allowsHitTesting(!addingRegion)
                        if !addingRegion, selectedID == region.id {
                            Circle().fill(Theme.accent).frame(width: 14, height: 14)
                                .offset(x: rect.maxX - 7, y: rect.maxY - 7)
                                .gesture(moveGesture(region: region, size: size, resize: true))
                        }
                    }
                    if let drawing {
                        Rectangle().fill(Theme.accent.opacity(0.2)).overlay(Rectangle().stroke(Theme.accent, lineWidth: 2))
                            .frame(width: drawing.width, height: drawing.height)
                            .offset(x: drawing.minX, y: drawing.minY).allowsHitTesting(false)
                    }
                }
                .frame(width: size.width, height: size.height)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.background(Color.black.opacity(0.06)).clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                addingRegion.toggle()
            } label: {
                Label(QreataL10n.tr(addingRegion ? "privacy.drawMode" : "privacy.moveMode"),
                      systemImage: addingRegion ? "plus" : "arrow.up.and.down.and.arrow.left.and.right")
            }.buttonStyle(.bordered).tint(Theme.accent)
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(Array(regions.enumerated()), id: \.element.id) { index, region in
                        Button { selectedID = region.id; addingRegion = false } label: {
                            HStack {
                                Image(systemName: region.mode == .blur ? "drop.halffull" : "rectangle.fill")
                                Text("\(QreataL10n.tr("privacy.region")) \(index + 1)")
                                Spacer()
                                if selectedID == region.id { Image(systemName: "checkmark") }
                            }.padding(9).background(selectedID == region.id ? Theme.accent.opacity(0.12) : Color.gray.opacity(0.06))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }.buttonStyle(.plain)
                    }
                }
            }.frame(maxHeight: 130)
            if let index = selectedIndex {
                HStack {
                    modeButton(.blur, index: index, title: "privacy.blur")
                    modeButton(.solid, index: index, title: "privacy.solid")
                }
                if regions[index].mode == .blur {
                    Text(QreataL10n.tr("privacy.strength")).font(.caption)
                    Slider(value: $regions[index].strength, in: 4...80, step: 2).tint(Theme.accent)
                }
                Button(role: .destructive) {
                    regions.remove(at: index); selectedID = regions.first?.id
                } label: { Label(QreataL10n.tr("privacy.remove"), systemImage: "trash") }
                .buttonStyle(.plain).foregroundStyle(Theme.accent)
            } else {
                Text(QreataL10n.tr("privacy.empty")).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Text(QreataL10n.tr("privacy.fixedHint")).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func modeButton(_ mode: PrivacyRegion.Mode, index: Int, title: String) -> some View {
        Button { regions[index].mode = mode } label: {
            Text(QreataL10n.tr(title)).font(.caption.bold()).frame(maxWidth: .infinity).padding(8)
                .background(regions[index].mode == mode ? Theme.accent.opacity(0.15) : Color.gray.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain)
    }

    private func moveGesture(region: PrivacyRegion, size: CGSize, resize: Bool) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                guard let index = regions.firstIndex(where: { $0.id == region.id }) else { return }
                if originalRect == nil { originalRect = regions[index] }
                guard let originalRect else { return }
                selectedID = region.id
                let dx = value.translation.width / size.width, dy = value.translation.height / size.height
                if resize {
                    regions[index].width = min(1 - originalRect.x, max(0.01, originalRect.width + dx))
                    regions[index].height = min(1 - originalRect.y, max(0.01, originalRect.height + dy))
                } else {
                    regions[index].x = min(1 - originalRect.width, max(0, originalRect.x + dx))
                    regions[index].y = min(1 - originalRect.height, max(0, originalRect.y + dy))
                }
            }.onEnded { _ in originalRect = nil }
    }

    private func drawGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in if addingRegion { drawing = dragRect(value, size: size) } }
            .onEnded { value in
                guard addingRegion else { return }
                let rect = dragRect(value, size: size); drawing = nil
                guard rect.width >= 4, rect.height >= 4 else { return }
                let region = PrivacyRegion(x: rect.minX / size.width, y: rect.minY / size.height,
                    width: rect.width / size.width, height: rect.height / size.height)
                regions.append(region); selectedID = region.id; addingRegion = false
            }
    }

    private func dragRect(_ value: DragGesture.Value, size: CGSize) -> CGRect {
        let a = CGPoint(x: min(size.width, max(0, value.startLocation.x)), y: min(size.height, max(0, value.startLocation.y)))
        let b = CGPoint(x: min(size.width, max(0, value.location.x)), y: min(size.height, max(0, value.location.y)))
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    @MainActor private func refresh() async {
        refreshing = true; defer { refreshing = false }
        do { sourceImage = try await loadImage(); error = nil; renderPreview() }
        catch { self.error = error.localizedDescription }
    }

    private func renderPreview() {
        guard let sourceImage else { return }
        // Show every configured region in the authoring canvas, including the selected
        // region outside the current playhead range. Actual playback is time-gated.
        let displayed = regions.map { region -> PrivacyRegion in
            var value = region; value.start = 0; value.end = nil; return value
        }
        let source = CIImage(cgImage: sourceImage)
        preview = context.createCGImage(PrivacyRenderer.image(source, regions: displayed, at: 0), from: source.extent)
    }
}

struct RecordingPrivacyControl: View {
    @ObservedObject var viewModel: RecorderViewModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { viewModel.choosePrivacyElements() } label: {
                Label(QreataL10n.tr("privacy.pickElements"), systemImage: "cursorarrow.click.2")
                    .font(.system(size: 13, weight: .semibold))
            }.buttonStyle(.plain)
            if viewModel.privateElementCount > 0 {
                Text("\(QreataL10n.tr("privacy.selectedElements")): \(viewModel.privateElementCount)")
                    .font(.caption).foregroundStyle(Theme.accent)
            }
        }
    }
}

struct EditorPrivacySection: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var player: PlayerController
    private var selected: PrivacyRegion? {
        viewModel.previewPrivacyRegions.first { $0.id == viewModel.selectedPrivacyRegionID }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                player.pause()
                player.seek(toEdited: min(viewModel.playheadEdited, max(0, viewModel.editedDuration - 1 / Double(max(1, viewModel.manifest.fps)))))
                viewModel.isCreatingPrivacy.toggle()
                viewModel.isCreatingZoom = false
            } label: {
                Label(QreataL10n.tr(viewModel.isCreatingPrivacy ? "privacy.drawActive" : "privacy.addInline"),
                      systemImage: viewModel.isCreatingPrivacy ? "xmark" : "plus")
                    .frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).tint(Theme.accent)
            Text(QreataL10n.tr("privacy.inlineHint")).font(.callout).foregroundStyle(.secondary)
            if let selected {
                HStack(spacing: 6) {
                    modeButton(.blur, region: selected)
                    modeButton(.solid, region: selected)
                }
                if selected.mode == .blur {
                    QreataLabeledSlider(QreataL10n.tr("privacy.strength"),
                        valueText: "\(Int(selected.strength))", value: Binding(get: { self.selected?.strength ?? 24 }, set: { value in
                            update(selected.id) { $0.strength = value }
                        }), in: 4...80, step: 2)
                }
                Button(role: .destructive) {
                    viewModel.setPrivacyRegions((viewModel.state.privacyRegions ?? []).filter { $0.id != selected.id })
                    viewModel.selectedPrivacyRegionID = nil
                } label: { Label(QreataL10n.tr("privacy.remove"), systemImage: "trash") }
                .buttonStyle(.plain).foregroundStyle(Theme.accent)
            }
            ForEach(Array((viewModel.state.privacyRegions ?? []).enumerated()), id: \.element.id) { index, region in
                Button {
                    player.pause(); viewModel.selectPrivacyRegion(region.id)
                    player.seek(toEdited: Timeline.editedTime(forSource: region.start, in: viewModel.state.segments))
                } label: {
                    HStack {
                        Text("\(QreataL10n.tr("privacy.region")) \(index + 1)")
                        Spacer()
                        if region.id == viewModel.selectedPrivacyRegionID { Image(systemName: "checkmark") }
                    }.padding(10).background(Theme.accent.opacity(region.id == viewModel.selectedPrivacyRegionID ? 0.16 : 0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain)
            }
            Text(QreataL10n.tr("privacy.fixedHint")).font(.caption).foregroundStyle(.secondary)
        }
    }
    private func modeButton(_ mode: PrivacyRegion.Mode, region: PrivacyRegion) -> some View {
        Button { update(region.id) { $0.mode = mode } } label: {
            Text(QreataL10n.tr(mode == .blur ? "privacy.blur" : "privacy.solid"))
                .font(.caption.bold()).frame(maxWidth: .infinity).padding(9)
                .background(region.mode == mode ? Theme.accent.opacity(0.16) : Color.gray.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain)
    }
    private func update(_ id: String, mutate: (inout PrivacyRegion) -> Void) {
        var regions = viewModel.state.privacyRegions ?? []
        guard let index = regions.firstIndex(where: { $0.id == id }) else { return }
        mutate(&regions[index]); viewModel.setPrivacyRegions(regions)
    }
}

@MainActor enum RecordingPrivacySnapshot {
    static func capture(target: CaptureTarget?, privacy: CapturePrivacyPolicy) async throws -> CGImage {
        let source = try await ScreenCaptureSourceFactory(target: target, privacy: privacy).resolve()
        let config = SCStreamConfiguration()
        let scale = min(1, 1440 / Double(max(1, source.widthInPoints)))
        config.width = max(2, Int(Double(source.widthInPoints) * scale))
        config.height = max(2, Int(Double(source.heightInPoints) * scale))
        config.showsCursor = false
        if let rect = source.sourceRectInPoints { config.sourceRect = rect }
        return try await SCScreenshotManager.captureImage(contentFilter: source.filter, configuration: config)
    }
}
