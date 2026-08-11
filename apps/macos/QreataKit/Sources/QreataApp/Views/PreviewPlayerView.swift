import AVFoundation
import AppKit
import CoreImage
import EditModel
import Recorder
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
        // Same time-gating as `layout.bubbleRect` itself (see this method's doc comment) —
        // `CameraBubbleEffectView` uses this to stop polling/compositing frames while the
        // bubble is invisible (opacity-hidden by the caller) instead of burning CPU on
        // Vision segmentation nobody can see the result of.
        let isVisible = layout.bubbleRect != nil

        return ZStack(alignment: .bottom) {
            if let background = camera.background {
                // Real effect rendering, not just a badge — mirrors the recorder's own
                // live bubble (`CameraPreviewWindowController`) so what the user drags
                // around here is what export will actually produce.
                CameraBubbleEffectView(player: player, background: background, isVisible: isVisible)
                    .frame(width: rect.width, height: rect.height)
                    .clipShape(cameraShape(shape))
            } else {
                PlayerLayerView(player: cameraPlayer)
                    .frame(width: rect.width, height: rect.height)
                    .clipShape(cameraShape(shape))
            }

            if camera.background != nil {
                cameraBackgroundBadge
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

    /// A tiny icon-only cue that a virtual-background effect is selected — now that
    /// `CameraBubbleEffectView` renders the effect for real, this is just a hint of WHAT
    /// kind of layer is under the cursor (rather than the v1 badge-only compromise's text
    /// label, which explained a compositing gap that no longer exists). Non-interactive —
    /// must never eat the bubble's own drag gesture.
    private var cameraBackgroundBadge: some View {
        Image(systemName: "person.and.background.dotted")
            .font(.caption2)
            .foregroundStyle(.white)
            .padding(6)
            .background(Circle().fill(Color.black.opacity(0.78)))
            .padding(.bottom, 6)
            .allowsHitTesting(false)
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

// MARK: - Camera bubble virtual-background effect (real rendering, not just a badge)

/// Drives `EditorCameraBubbleCompositor.tick(...)` at the display's refresh rate via
/// `TimelineView(.animation)` — a SwiftUI-native frame pump, no `CVDisplayLink`/`Timer`
/// needed. Only actually pumps frames while `isVisible` (the bubble's own time-gating,
/// see `PreviewPlayerView.cameraBubble`'s doc comment) — invisible-but-mounted (opacity 0,
/// kept alive to preserve `AVPlayer` identity) must not burn CPU on Vision segmentation
/// nobody can see.
private struct CameraBubbleEffectView: View {
    @ObservedObject var player: PlayerController
    let background: CameraBackgroundEffect
    let isVisible: Bool

    @StateObject private var compositor = EditorCameraBubbleCompositor()

    var body: some View {
        // Qualified `SwiftUI.TimelineView` — this module has its own unrelated
        // `TimelineView` (the editor's timeline strip, `Views/TimelineView.swift`), which
        // would otherwise shadow SwiftUI's.
        SwiftUI.TimelineView(.animation) { _ in
            // `let _ = pump()` runs the frame pump as a side effect of evaluating this
            // frame's content — `TimelineView`'s closure re-evaluates at the display's
            // refresh rate regardless, so this is the frame-pump call the type's doc
            // comment describes; `EditorCameraBubbleCompositor.tick` only ever mutates its
            // `@Published cgImage` later, asynchronously, so this never triggers a SwiftUI
            // "publishing changes from within view updates" warning.
            let _ = pump()
            Group {
                if let cgImage = compositor.cgImage {
                    Image(decorative: cgImage, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Color.black
                }
            }
        }
    }

    private func pump() {
        guard isVisible, let output = player.cameraVideoOutput, let cameraPlayer = player.cameraPlayer else { return }
        compositor.tick(output: output, currentTime: cameraPlayer.currentTime(), background: background)
    }
}

/// Composites one camera frame with a `CameraBackgroundEffect` for the editor's WYSIWYG
/// preview bubble — the SAME `CameraEffectCompositor` (`RenderEngine`) + `PersonSegmentationLive`
/// combination the live recording bubble (`CameraPreviewWindowController`) and the export
/// pass (`RenderLoopLive`) both use, so preview/recording/export never visibly disagree
/// about what an effect looks like. An `ObservableObject` (not a struct) so it survives
/// across `PreviewPlayerView`'s frequent re-renders via `@StateObject` — `PersonSegmentationLive`
/// and the mask cache both need to persist between ticks.
///
/// `Live`-ish: excluded from the coverage gate as thin AVFoundation/Vision/Core Image IO,
/// same rationale as `CameraPreviewWindowController`'s own compositor (its closest
/// relative — the two intentionally share almost the same shape).
@MainActor
final class EditorCameraBubbleCompositor: ObservableObject {
    @Published private(set) var cgImage: CGImage?

    private var isProcessing = false
    private var lastMask: CIImage?
    private var frameIndex = 0
    private var lastBackground: CameraBackgroundEffect?
    private var hasLoggedFirstFrame = false
    private let processingQueue = DispatchQueue(label: "editor.camera.bubble.compositor")
    private let ciContext: CIContext = {
        if let device = MTLCreateSystemDefaultDevice() { return CIContext(mtlDevice: device) }
        return CIContext()
    }()
    private let segmentation = PersonSegmentationLive()

    /// Pulls the current frame from `output` (`nil` if none is available yet at
    /// `currentTime` — a normal, silent no-op, not an error) and, if not already busy
    /// compositing a previous frame, composites and publishes it. Mask recomputed every
    /// other frame (matches the live bubble's own throttling), reused otherwise.
    func tick(output: AVPlayerItemVideoOutput, currentTime: CMTime, background: CameraBackgroundEffect) {
        guard !isProcessing else { return }
        guard let pixelBuffer = output.copyPixelBuffer(forItemTime: currentTime, itemTimeForDisplay: nil) else { return }

        if background != lastBackground {
            FileLog.log("EditorCameraBubbleCompositor.tick: background changed to \(Self.describe(background))")
            lastBackground = background
            lastMask = nil
            frameIndex = 0
            hasLoggedFirstFrame = false
        }

        isProcessing = true
        frameIndex += 1
        let recomputeMask = lastMask == nil || frameIndex.isMultiple(of: 2)
        let input = UncheckedSendableBox((pixelBuffer: pixelBuffer, background: background,
                                          cachedMask: lastMask, seg: segmentation))
        let context = ciContext

        processingQueue.async { [weak self] in
            let (pixelBuffer, background, cachedMask, seg) = input.value
            var mask = cachedMask
            if recomputeMask {
                mask = seg.mask(for: pixelBuffer)
                if mask == nil {
                    FileLog.log("EditorCameraBubbleCompositor.tick: segmentation returned no mask (background=\(Self.describe(background)))")
                }
            }
            let source = CIImage(cvPixelBuffer: pixelBuffer)
            let composed = CameraEffectCompositor.apply(background, to: source, mask: mask)
            let cgImage = context.createCGImage(composed, from: composed.extent)

            Task { @MainActor in
                guard let self else { return }
                self.isProcessing = false
                if let mask { self.lastMask = mask }
                if let cgImage {
                    self.cgImage = cgImage
                    if !self.hasLoggedFirstFrame {
                        self.hasLoggedFirstFrame = true
                        FileLog.log("EditorCameraBubbleCompositor.tick: first composited frame displayed (background=\(Self.describe(background)))")
                    }
                }
            }
        }
    }

    private nonisolated static func describe(_ background: CameraBackgroundEffect) -> String {
        switch background {
        case .blur(let intensity): "blur(\(intensity))"
        case .color(let hex): "color(\(hex))"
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
