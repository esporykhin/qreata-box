import AVFoundation
import AppKit
import EditModel
import SwiftUI

/// Layered preview: background, the screen video (scaled/panned per the active zoom
/// region), and an optional draggable camera bubble on top.
public struct PreviewPlayerView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var player: PlayerController

    public init(viewModel: EditorViewModel, player: PlayerController) {
        self.viewModel = viewModel
        self.player = player
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack {
                backgroundLayer

                videoLayer
                    .padding(viewModel.state.videoPadding / 4)

                if let camera = viewModel.state.cameraLayer, let cameraPlayer = player.cameraPlayer,
                   camera.enabled, viewModel.cameraVisible(atSource: viewModel.playheadSource) {
                    cameraBubble(camera, cameraPlayer: cameraPlayer, in: proxy.size)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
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

    private var videoLayer: some View {
        let transform = viewModel.zoomTransform(atSource: viewModel.playheadSource)
        let anchor = UnitPoint(x: transform.focusX / 100, y: transform.focusY / 100)
        return PlayerLayerView(player: player.screenPlayer)
            .clipShape(RoundedRectangle(cornerRadius: viewModel.state.videoBorderRadius))
            .scaleEffect(transform.scale, anchor: anchor)
            .animation(player.isPlaying ? .linear(duration: 0.08) : nil, value: transform.scale)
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
                        var updated = camera
                        updated.x = value.location.x / size.width * 100
                        updated.y = value.location.y / size.height * 100
                        viewModel.setCameraLayer(CameraLayerLogic.clamp(updated))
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
