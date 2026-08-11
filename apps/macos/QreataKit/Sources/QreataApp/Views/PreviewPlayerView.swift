import AVFoundation
import AppKit
import EditModel
import RenderEngine
import SwiftUI

/// Layered preview: background, the screen video (scaled/panned per the active zoom
/// region), and an optional draggable camera bubble on top.
public struct PreviewPlayerView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var player: PlayerController

    /// Remembers the camera bubble's `x`/`y` (in frame %) at the start of an in-flight
    /// drag, so `onChanged` can apply the gesture's translation as a delta instead of
    /// reinterpreting `value.location` (which is in the bubble's own local space, not
    /// the preview frame's).
    @State private var cameraDragStartPercent: CGPoint?

    public init(viewModel: EditorViewModel, player: PlayerController) {
        self.viewModel = viewModel
        self.player = player
    }

    public var body: some View {
        GeometryReader { proxy in
            // Canonical export geometry (`RenderEngine.LayoutMath`), resolved against the
            // preview's own point size instead of output pixels. `LayoutMath`'s coordinate
            // space is already top-left/SwiftUI-native (no flip needed here) — that's the
            // whole point of routing the preview through it: this view stops carrying its
            // own copy of the padding/radius/zoom-offset/bubble formulas, so preview and
            // export can never drift apart.
            let layout = LayoutMath.frameLayout(atSource: viewModel.playheadSource,
                                                 state: viewModel.state,
                                                 outputWidth: Int(proxy.size.width),
                                                 outputHeight: Int(proxy.size.height))

            ZStack {
                backgroundLayer

                videoLayer(layout: layout)

                // `camera.enabled` (a deliberate, infrequent user toggle) is the only
                // structural condition — it's what actually adds/removes this branch from
                // the view tree, tearing down and rebuilding `cameraBubble`'s underlying
                // `AVPlayerLayer`-backed `NSView` (`PlayerLayerView`/`PlayerLayerHostView`)
                // each time. `layout.bubbleRect` (from `LayoutMath`, same time-gating as
                // export) depends on `playheadSource`, which changes ~30×/s during playback
                // (`PlayerController`'s periodic time observer) — an `if` gated on it
                // directly would tear down and rebuild that same `NSView` on every
                // hidden-range boundary crossing, which was a suspected (if unconfirmed)
                // contributor to the camera bubble staying on a static frame. Using
                // `.opacity`/`.allowsHitTesting` instead keeps the player layer's identity —
                // and thus its live `AVPlayer` attachment — continuous across visibility
                // changes.
                if let camera = viewModel.state.cameraLayer, let cameraPlayer = player.cameraPlayer,
                   camera.enabled {
                    let visible = layout.bubbleRect != nil
                    cameraBubble(camera, cameraPlayer: cameraPlayer, layout: layout, in: proxy.size)
                        .opacity(visible ? 1 : 0)
                        .allowsHitTesting(visible)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(Rectangle())
            .onTapGesture { location in
                guard viewModel.isCreatingZoom else { return }
                let x = min(100, max(0, location.x / proxy.size.width * 100))
                let y = min(100, max(0, location.y / proxy.size.height * 100))
                viewModel.handleZoomCreationTap(x: x, y: y)
            }
        }
        .clipped()
    }

    // MARK: - Background

    @ViewBuilder
    private var backgroundLayer: some View {
        let background = viewModel.state.background
        switch background.type {
        case .solid:
            Color(hex: background.color ?? "#000000")
        case .gradient:
            LinearGradient(
                colors: [Color(hex: background.gradientFrom ?? "#000000"),
                         Color(hex: background.gradientTo ?? "#000000")],
                startPoint: .top, endPoint: .bottom)
                .rotationEffect(.degrees(background.gradientAngle ?? 0))
        case .blur:
            // v1 placeholder: real backdrop blur lands in Plan 4's export renderer.
            Color(white: 0.08)
        case .image:
            if let urlString = background.imageUrl, let url = URL(string: urlString) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Color.black
                    }
                }
            } else {
                Color.black
            }
        }
    }

    // MARK: - Video

    /// Renders the screen video at the export-canon `videoRect`, scaled/panned per
    /// `layout.zoomScale`/`zoomOffset` (both already resolved by `LayoutMath` against this
    /// same `layout.videoRect`, clamped to the scale's overhang so no background peeks
    /// through at the edges). `cornerRadius` clips *after* the scale/offset so the radius
    /// itself never scales with the zoom — same ordering as the export compositor.
    private func videoLayer(layout: FrameLayout) -> some View {
        PlayerLayerView(player: player.screenPlayer)
            .frame(width: layout.videoRect.width, height: layout.videoRect.height)
            .scaleEffect(layout.zoomScale, anchor: .center)
            .offset(x: layout.zoomOffset.x, y: layout.zoomOffset.y)
            .animation(player.isPlaying ? .linear(duration: 0.08) : nil, value: layout.zoomScale)
            .clipShape(RoundedRectangle(cornerRadius: layout.cornerRadius))
            .position(x: layout.videoRect.midX, y: layout.videoRect.midY)
    }

    // MARK: - Camera bubble

    private func cameraBubble(_ camera: CameraLayer, cameraPlayer: AVPlayer, layout: FrameLayout,
                               in size: CGSize) -> some View {
        // `layout.bubbleRect`/`bubbleShape` are the export-canon geometry (`LayoutMath`,
        // clamped so the bubble stays fully on-frame) for whichever instant is currently
        // visible. When the bubble is time-hidden (`bubbleRect == nil`) this view is still
        // kept in the tree at `opacity(0)` (see `body`'s comment on why), so it still needs
        // *some* rect to lay out against; `fallbackBubbleRect` reproduces the plain
        // percent→point mapping for that inert case only — it never affects what's drawn on
        // screen.
        let rect = layout.bubbleRect ?? fallbackBubbleRect(camera, in: size)
        let shape = layout.bubbleShape ?? camera.shape

        return ZStack(alignment: .bottom) {
            PlayerLayerView(player: cameraPlayer)
                .frame(width: rect.width, height: rect.height)
                .clipShape(cameraShape(shape))

            if let background = camera.background {
                cameraBackgroundBadge(background)
            }
        }
        .frame(width: rect.width, height: rect.height)
        .position(x: rect.midX, y: rect.midY)
        .gesture(
            DragGesture()
                .onChanged { value in
                    let start = cameraDragStartPercent ?? CGPoint(x: camera.x, y: camera.y)
                    if cameraDragStartPercent == nil { cameraDragStartPercent = start }
                    var updated = camera
                    updated.x = start.x + value.translation.width / size.width * 100
                    updated.y = start.y + value.translation.height / size.height * 100
                    viewModel.setCameraLayer(CameraLayerLogic.clamp(updated))
                }
                .onEnded { _ in
                    cameraDragStartPercent = nil
                }
        )
    }

    /// The WYSIWYG preview doesn't render the virtual-background effect itself in v1 (only
    /// the export pass does — see `CameraEffectCompositor`/`RenderLoopLive`), so this badge
    /// is the only cue the user gets that a background IS selected and WILL apply at
    /// export. Non-interactive — it must never eat the bubble's own drag gesture.
    private func cameraBackgroundBadge(_ background: CameraBackgroundEffect) -> some View {
        Label(cameraBackgroundBadgeText(background), systemImage: "person.and.background.dotted")
            .font(.caption2)
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.black.opacity(0.78)))
            .padding(.bottom, 6)
            .allowsHitTesting(false)
    }

    private func cameraBackgroundBadgeText(_ background: CameraBackgroundEffect) -> String {
        switch background {
        case .blur: "Фон: Размытие"
        case .color: "Фон: Цвет"
        }
    }

    private func fallbackBubbleRect(_ camera: CameraLayer, in size: CGSize) -> CGRect {
        let minDimension = min(size.width, size.height)
        let bubbleSize = minDimension * camera.size / 100
        let center = CGPoint(x: size.width * camera.x / 100, y: size.height * camera.y / 100)
        return CGRect(x: center.x - bubbleSize / 2, y: center.y - bubbleSize / 2,
                       width: bubbleSize, height: bubbleSize)
    }

    private func cameraShape(_ shape: CameraShape) -> AnyShape {
        switch shape {
        case .circle: AnyShape(Circle())
        case .rounded: AnyShape(RoundedRectangle(cornerRadius: 16))
        case .square: AnyShape(Rectangle())
        }
    }
}

// MARK: - AVPlayerLayer bridging

/// Hosts an `AVPlayerLayer` as the view's own layer so it participates in normal SwiftUI
/// layout via `NSViewRepresentable`.
final class PlayerLayerHostView: NSView {
    let playerLayer = AVPlayerLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        wantsLayer = true
        layer = playerLayer
        playerLayer.videoGravity = .resizeAspectFill
    }
}

struct PlayerLayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> PlayerLayerHostView {
        let view = PlayerLayerHostView()
        view.playerLayer.player = player
        return view
    }

    func updateNSView(_ nsView: PlayerLayerHostView, context: Context) {
        if nsView.playerLayer.player !== player {
            nsView.playerLayer.player = player
        }
    }
}

// MARK: - Color(hex:)

extension Color {
    /// Parses `#RGB`, `#RRGGBB`, or `#AARRGGBB` hex strings; falls back to black.
    init(hex: String) {
        var sanitized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        sanitized.removeAll { $0 == "#" }

        var value: UInt64 = 0
        Scanner(string: sanitized).scanHexInt64(&value)

        let a, r, g, b: UInt64
        switch sanitized.count {
        case 3:
            (a, r, g, b) = (255,
                            (value >> 8 & 0xF) * 17,
                            (value >> 4 & 0xF) * 17,
                            (value & 0xF) * 17)
        case 6:
            (a, r, g, b) = (255, value >> 16 & 0xFF, value >> 8 & 0xFF, value & 0xFF)
        case 8:
            (a, r, g, b) = (value >> 24 & 0xFF, value >> 16 & 0xFF, value >> 8 & 0xFF, value & 0xFF)
        default:
            (a, r, g, b) = (255, 0, 0, 0)
        }

        self.init(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255,
                   opacity: Double(a) / 255)
    }
}
