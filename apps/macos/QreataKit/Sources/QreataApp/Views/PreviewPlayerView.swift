import AVFoundation
import AppKit
import EditModel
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
            ZStack {
                backgroundLayer

                videoLayer(in: proxy.size)
                    .padding(viewModel.state.videoPadding / 4)

                // `camera.enabled` (a deliberate, infrequent user toggle) is the only
                // structural condition — it's what actually adds/removes this branch from
                // the view tree, tearing down and rebuilding `cameraBubble`'s underlying
                // `AVPlayerLayer`-backed `NSView` (`PlayerLayerView`/`PlayerLayerHostView`)
                // each time. `cameraVisible(atSource:)` depends on `playheadSource`, which
                // changes ~30×/s during playback (`PlayerController`'s periodic time
                // observer) — an `if` gated on it directly would tear down and rebuild that
                // same `NSView` on every hidden-range boundary crossing, which was a
                // suspected (if unconfirmed) contributor to the camera bubble staying on a
                // static frame. Using `.opacity`/`.allowsHitTesting` instead keeps the
                // player layer's identity — and thus its live `AVPlayer` attachment —
                // continuous across visibility changes.
                if let camera = viewModel.state.cameraLayer, let cameraPlayer = player.cameraPlayer,
                   camera.enabled {
                    let visible = viewModel.cameraVisible(atSource: viewModel.playheadSource)
                    cameraBubble(camera, cameraPlayer: cameraPlayer, in: proxy.size)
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

    /// Scales the video around its center and offsets it so the zoom region's focus
    /// point ends up centered in the frame (rather than merely pinned in place, which is
    /// what a bare `scaleEffect(anchor:)` would do). The offset is clamped to half the
    /// scale's overhang so the frame stays fully covered — no background peeking through
    /// at the edges. `cornerRadius` clips *after* the scale/offset so the radius itself
    /// never scales with the zoom.
    private func videoLayer(in size: CGSize) -> some View {
        let transform = viewModel.zoomTransform(atSource: viewModel.playheadSource)
        let scale = transform.scale
        let overhangX = (scale - 1) * size.width / 2
        let overhangY = (scale - 1) * size.height / 2
        let rawOffsetX = (50 - transform.focusX) / 100 * (scale - 1) * size.width
        let rawOffsetY = (50 - transform.focusY) / 100 * (scale - 1) * size.height
        let offsetX = min(abs(overhangX), max(-abs(overhangX), rawOffsetX))
        let offsetY = min(abs(overhangY), max(-abs(overhangY), rawOffsetY))

        return PlayerLayerView(player: player.screenPlayer)
            .scaleEffect(scale, anchor: .center)
            .offset(x: offsetX, y: offsetY)
            .animation(player.isPlaying ? .linear(duration: 0.08) : nil, value: transform.scale)
            .clipShape(RoundedRectangle(cornerRadius: viewModel.state.videoBorderRadius))
    }

    // MARK: - Camera bubble

    private func cameraBubble(_ camera: CameraLayer, cameraPlayer: AVPlayer, in size: CGSize) -> some View {
        let minDimension = min(size.width, size.height)
        let bubbleSize = minDimension * camera.size / 100
        let position = CGPoint(x: size.width * camera.x / 100, y: size.height * camera.y / 100)

        return PlayerLayerView(player: cameraPlayer)
            .frame(width: bubbleSize, height: bubbleSize)
            .clipShape(cameraShape(camera.shape))
            .position(position)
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
