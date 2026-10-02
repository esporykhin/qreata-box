import EditModel
import RenderEngine
import SwiftUI

struct PrivacyPreviewOverlay: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var player: PlayerController
    let layout: FrameLayout
    @State private var drawing: CGRect?
    @State private var original: PrivacyRegion?
    private var imageRect: CGRect {
        PrivacyEditingMath.imageRect(videoRect: layout.videoRect,
            sourceSize: CGSize(width: viewModel.manifest.width, height: viewModel.manifest.height),
            zoom: layout.zoomScale, offset: layout.zoomOffset, fill: viewModel.manifest.isCameraOnly)
    }
    var body: some View {
        ZStack(alignment: .topLeading) {
            if viewModel.isCreatingPrivacy {
                Rectangle().fill(Theme.accent.opacity(0.025)).contentShape(Rectangle())
                    .frame(width: layout.videoRect.width, height: layout.videoRect.height)
                    .position(x: layout.videoRect.midX, y: layout.videoRect.midY)
                    .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("privacyPreview"))
                        .onChanged { value in
                            player.pause()
                            drawing = selection(value)
                        }.onEnded { value in
                            let rect = selection(value)
                            drawing = nil
                            guard rect.width >= 4, rect.height >= 4 else { return }
                            viewModel.addPrivacyRegion(rect: PrivacyEditingMath.normalized(rect, in: imageRect))
                        })
            }
            ForEach(Array(viewModel.previewPrivacyRegions.enumerated()), id: \.element.id) { index, region in
                if region.isActive(at: viewModel.playheadSource) {
                    regionView(region, index: index)
                }
            }
            if let drawing {
                Rectangle().fill(Theme.accent.opacity(0.18)).overlay(Rectangle().stroke(Theme.accent, lineWidth: 2))
                    .frame(width: drawing.width, height: drawing.height).position(x: drawing.midX, y: drawing.midY)
                    .allowsHitTesting(false)
            }
        }
        .coordinateSpace(name: "privacyPreview")
        .onDisappear { viewModel.finishPrivacyDrag() }
    }
    private func selection(_ value: DragGesture.Value) -> CGRect {
        let rect = CGRect(x: min(value.startLocation.x, value.location.x), y: min(value.startLocation.y, value.location.y),
                          width: abs(value.location.x - value.startLocation.x), height: abs(value.location.y - value.startLocation.y))
            .intersection(layout.videoRect).intersection(imageRect)
        return rect.isNull ? .zero : rect
    }
    private func regionView(_ region: PrivacyRegion, index: Int) -> some View {
        let rect = CGRect(x: imageRect.minX + region.x * imageRect.width,
            y: imageRect.minY + region.y * imageRect.height, width: region.width * imageRect.width,
            height: region.height * imageRect.height)
        let visible = rect.intersection(layout.videoRect)
        let selected = region.id == viewModel.selectedPrivacyRegionID
        return ZStack(alignment: .topLeading) {
            if !visible.isNull, visible.width > 0, visible.height > 0 {
                Rectangle().fill(Color.white.opacity(0.001))
                    .overlay(Rectangle().stroke(Theme.accent, style: StrokeStyle(lineWidth: selected ? 2 : 1, dash: selected ? [] : [4, 3])))
                    .frame(width: visible.width, height: visible.height).position(x: visible.midX, y: visible.midY)
                    .onTapGesture { player.pause(); viewModel.selectPrivacyRegion(region.id) }
                    .gesture(gesture(region, corner: nil))
                Text("\(index + 1)").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                    .padding(4).background(Theme.accent).clipShape(RoundedRectangle(cornerRadius: 4))
                    .position(x: visible.minX + 10, y: visible.minY + 10).allowsHitTesting(false)
                if selected {
                    ForEach(0..<4) { corner in
                        let point = CGPoint(x: corner % 2 == 0 ? rect.minX : rect.maxX,
                                            y: corner < 2 ? rect.minY : rect.maxY)
                        if layout.videoRect.insetBy(dx: -1, dy: -1).contains(point) {
                            RoundedRectangle(cornerRadius: 3).fill(.white).overlay(RoundedRectangle(cornerRadius: 3).stroke(Theme.accent, lineWidth: 2))
                                .frame(width: 12, height: 12).padding(5).contentShape(Rectangle())
                                .position(point).gesture(gesture(region, corner: corner))
                        }
                    }
                }
            }
        }.allowsHitTesting(!viewModel.isCreatingPrivacy)
    }
    private func gesture(_ region: PrivacyRegion, corner: Int?) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("privacyPreview"))
            .onChanged { value in
                if original == nil { original = region; player.pause(); viewModel.selectPrivacyRegion(region.id) }
                guard var next = original else { return }
                let dx = value.translation.width / imageRect.width, dy = value.translation.height / imageRect.height
                if let corner {
                    let right = next.x + next.width, bottom = next.y + next.height
                    if corner % 2 == 0 { next.x = min(right - 0.01, max(0, next.x + dx)); next.width = right - next.x }
                    else { next.width = min(1 - next.x, max(0.01, next.width + dx)) }
                    if corner < 2 { next.y = min(bottom - 0.01, max(0, next.y + dy)); next.height = bottom - next.y }
                    else { next.height = min(1 - next.y, max(0.01, next.height + dy)) }
                } else {
                    next.x = min(1 - next.width, max(0, next.x + dx))
                    next.y = min(1 - next.height, max(0, next.y + dy))
                }
                viewModel.privacyDraft = next
            }.onEnded { _ in viewModel.finishPrivacyDrag(); original = nil }
    }
}
