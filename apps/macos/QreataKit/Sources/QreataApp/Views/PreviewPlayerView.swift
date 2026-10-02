import AVFoundation
import AppKit
import CoreImage
import EditModel
import Recorder
import RenderEngine
import SwiftUI
import Transcription

/// Layered preview: background, the screen video (scaled/panned per the active zoom
/// region), and an optional draggable camera bubble on top.
public struct PreviewPlayerView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var player: PlayerController
    let transcript: Transcript?
    let isExporting: Bool

    /// Remembers the camera bubble's `x`/`y` (in frame %) at the start of an in-flight
    /// drag, so `onChanged` can apply the gesture's translation as a delta instead of
    /// reinterpreting `value.location` (which is in the bubble's own local space, not
    /// the preview frame's).
    @State private var cameraDragStartPercent: CGPoint?

    public init(viewModel: EditorViewModel, player: PlayerController, transcript: Transcript? = nil,
                isExporting: Bool = false) {
        self.viewModel = viewModel
        self.player = player
        self.transcript = transcript
        self.isExporting = isExporting
    }

    public var body: some View {
        GeometryReader { proxy in
            // The GeometryReader's canvas has an ARBITRARY aspect (whatever the editor
            // window happens to be sized to) while the recorded video has the MANIFEST's
            // aspect — the two agree only by coincidence. `outputFrame` is the
            // manifest-aspect rect, letterboxed (aspect-fit + centered) inside the canvas;
            // every export-canon layout computation below is resolved against ITS size,
            // not the canvas's, and then positioned at its origin. Getting this wrong
            // (resolving `LayoutMath` against the canvas directly, as an earlier version
            // did) is what caused the "padding crops instead of scaling" bug: `videoRect`
            // inherited the canvas's aspect while the video itself keeps the manifest's,
            // so the player layer's `.resizeAspectFill` gravity cropped instead of
            // scaling. Export itself was never affected (its output size already equals
            // the manifest size) — only this preview mapping was wrong.
            let outputFrame = Self.outputFrame(manifestWidth: viewModel.manifest.width,
                                                manifestHeight: viewModel.manifest.height,
                                                in: proxy.size)

            // Canonical export geometry (`RenderEngine.LayoutMath`), resolved against
            // `outputFrame`'s point size instead of output pixels — `LayoutMath`'s
            // coordinate space is already top-left/SwiftUI-native (no flip needed here).
            let layout = LayoutMath.frameLayout(atSource: viewModel.playheadSource,
                                                 state: viewModel.state,
                                                 outputWidth: Int(outputFrame.width.rounded()),
                                                 outputHeight: Int(outputFrame.height.rounded()))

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
                    cameraBubble(camera, cameraPlayer: cameraPlayer, layout: layout, in: outputFrame.size)
                        .animation(.spring(response: 0.42, dampingFraction: 0.88), value: camera.layout)
                        .animation(.spring(response: 0.42, dampingFraction: 0.88), value: camera.x)
                        .animation(.spring(response: 0.42, dampingFraction: 0.88), value: camera.y)
                        .animation(.spring(response: 0.42, dampingFraction: 0.88), value: camera.columnWidth)
                        .opacity(visible ? 1 : 0)
                        .allowsHitTesting(visible)
                }

                // On top of everything, including the camera bubble — matches export
                // ordering (`RenderLoopLive` draws the cursor after bubble compositing).
                if viewModel.effectiveCursorLayer.enabled {
                    cursorOverlay
                        .frame(width: layout.videoRect.width, height: layout.videoRect.height)
                        .scaleEffect(layout.zoomScale)
                        .offset(x: layout.zoomOffset.x, y: layout.zoomOffset.y)
                        .clipShape(RoundedRectangle(cornerRadius: layout.cornerRadius, style: .continuous))
                        .position(x: layout.videoRect.midX, y: layout.videoRect.midY)
                }

                if viewModel.showPrivacyEditor, !isExporting {
                    PrivacyPreviewOverlay(viewModel: viewModel, player: player, layout: layout)
                        .frame(width: outputFrame.width, height: outputFrame.height)
                }

                if viewModel.captionsEnabled, !viewModel.state.hasMicrophoneEdit(at: viewModel.playheadSource), let transcript {
                    VideoCaptionOverlay(transcript: transcript, sourceTime: viewModel.playheadSource)
                }
            }
            // Everything above is laid out in `outputFrame`-LOCAL coordinates (same
            // convention `LayoutMath`/export use); sizing the `ZStack` to `outputFrame`
            // and positioning it at its center converts that once, here, instead of every
            // layer separately. Nothing paints outside this frame — the canvas area around
            // it (the letterbox bars) shows whatever's behind `PreviewPlayerView` itself
            // (the editor window's own canvas color, `Theme.Light.canvas` in
            // `EditorWindowView`), per spec: the project background belongs INSIDE the
            // output frame, not the window chrome around it.
            .frame(width: outputFrame.width, height: outputFrame.height)
            .position(x: outputFrame.midX, y: outputFrame.midY)
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(Rectangle())
            .onTapGesture { location in
                guard viewModel.isCreatingZoom else { return }
                let localX = location.x - outputFrame.minX
                let localY = location.y - outputFrame.minY
                let x = min(100, max(0, localX / outputFrame.width * 100))
                let y = min(100, max(0, localY / outputFrame.height * 100))
                viewModel.handleZoomCreationTap(x: x, y: y)
            }
        }
        .clipped()
    }

    /// Aspect-fits a `manifestWidth`×`manifestHeight` rect into `canvasSize`, centered
    /// (classic letterbox/pillarbox math). Falls back to filling the whole canvas when
    /// either size is degenerate (zero manifest dimensions, or a not-yet-laid-out
    /// `GeometryReader` reporting a zero canvas) rather than dividing by zero.
    private static func outputFrame(manifestWidth: Int, manifestHeight: Int, in canvasSize: CGSize) -> CGRect {
        guard manifestWidth > 0, manifestHeight > 0, canvasSize.width > 0, canvasSize.height > 0 else {
            return CGRect(origin: .zero, size: canvasSize)
        }
        let manifestAspect = CGFloat(manifestWidth) / CGFloat(manifestHeight)
        let canvasAspect = canvasSize.width / canvasSize.height

        let size: CGSize
        if manifestAspect > canvasAspect {
            // Manifest is relatively wider than the canvas: width-constrained (letterbox
            // bars top/bottom).
            let width = canvasSize.width
            size = CGSize(width: width, height: width / manifestAspect)
        } else {
            // Manifest is relatively taller (or equal): height-constrained (pillarbox
            // bars left/right).
            let height = canvasSize.height
            size = CGSize(width: height * manifestAspect, height: height)
        }
        let origin = CGPoint(x: (canvasSize.width - size.width) / 2, y: (canvasSize.height - size.height) / 2)
        return CGRect(origin: origin, size: size)
    }

    // MARK: - Background

    @ViewBuilder
    private var backgroundLayer: some View {
        let background = viewModel.state.background
        switch background.type {
        case .solid:
            Color(hex: background.color ?? "#000000")
        case .gradient:
            GradientBackgroundView(from: background.gradientFrom ?? "#000000",
                                   to: background.gradientTo ?? "#000000",
                                   angle: background.gradientAngle ?? 0)
        case .blur:
            // v1 placeholder: real backdrop blur lands in Plan 4's export renderer.
            Color(white: 0.08)
        case .image:
            if let url = BackgroundImageReference.resolve(background.imageUrl, projectURL: viewModel.projectURL) {
                if url.isFileURL, let image = NSImage(contentsOf: url) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image {
                            image.resizable().aspectRatio(contentMode: .fill)
                        } else {
                            Color.black
                        }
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
        // `.resizeAspect`, not the default `.resizeAspectFill` (still used by the camera
        // bubble below, where cropping-to-fill a circle/square IS the intended look): now
        // that `videoRect` is resolved against `outputFrame` (manifest aspect), the video
        // exactly fills it either way — this is defensive, so a future geometry change
        // scales instead of silently cropping again rather than relying on the aspects
        // happening to match.
        PlayerLayerView(player: player.screenPlayer,
                        videoGravity: viewModel.manifest.isCameraOnly ? .resizeAspectFill : .resizeAspect,
                        cornerRadius: layout.cornerRadius,
                        zoomScale: layout.zoomScale, zoomOffset: layout.zoomOffset)
            .frame(width: layout.videoRect.width, height: layout.videoRect.height)
            .animation(player.isPlaying ? .linear(duration: 0.08) : nil, value: layout.zoomScale)
            .clipShape(RoundedRectangle(cornerRadius: layout.cornerRadius, style: .continuous))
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
        let isVisible = layout.bubbleRect != nil && !isExporting

        return ZStack(alignment: .bottom) {
            if let background = camera.background {
                // Real effect rendering — mirrors the recorder's own live bubble
                // (`CameraPreviewWindowController`) so what the user drags around here is
                // what export will actually produce. No overlay badge: this preview IS
                // the actual effect, not a stand-in for one (the pre-`EditorCameraBubbleCompositor`
                // era's "can't render the effect live yet" indicator is gone for good).
                CameraBubbleEffectView(player: player, background: background, isVisible: isVisible)
                    .frame(width: rect.width, height: rect.height)
                    .clipShape(cameraShape(shape, in: rect.size))
            } else {
                PlayerLayerView(player: cameraPlayer, cornerRadius: shape == .circle ? rect.width / 2 :
                                    (shape == .rounded ? min(rect.width, rect.height) * 0.2 : 0))
                    .frame(width: rect.width, height: rect.height)
                    .clipShape(cameraShape(shape, in: rect.size))
            }
        }
        .frame(width: rect.width, height: rect.height)
        .position(x: rect.midX, y: rect.midY)
        .gesture(
            DragGesture()
                .onChanged { value in
                    guard camera.layout == .overlay else { return }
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

    // MARK: - Cursor overlay

    /// Draws the recorded-cursor overlay (arrow + optional click-highlight rings) at
    /// `viewModel.playheadSource`, using the SAME `CursorArrow`/`CursorClickHighlight`
    /// pure math `RenderLoopLive`'s export compositor draws with `CGContext` — here via a
    /// SwiftUI `Canvas`/`Path` instead, since the preview is already y-down/top-left
    /// (SwiftUI's own convention, which is exactly how `CursorArrow.path` is authored) so
    /// no `CoordinateFlip` is needed, unlike the Core Image export path.
    private var cursorOverlay: some View {
        Canvas { context, size in
            let cursorLayer = viewModel.effectiveCursorLayer
            let sourceTime = viewModel.state.screenImageTime(at: viewModel.playheadSource, fps: viewModel.manifest.fps)
            guard let position = viewModel.cursorTimeline.position(at: sourceTime) else { return }

            if cursorLayer.clickHighlight {
                for ring in viewModel.cursorTimeline.clickHighlights(at: sourceTime, size: cursorLayer.size) {
                    let center = CGPoint(x: ring.x * size.width, y: ring.y * size.height)
                    let rect = CGRect(x: center.x - ring.radius, y: center.y - ring.radius,
                                      width: ring.radius * 2, height: ring.radius * 2)
                    context.fill(Path(ellipseIn: rect), with: .color(Theme.accent.opacity(ring.alpha)))
                }
            }

            let arrowHeight = CursorArrow.baseHeight * cursorLayer.size
            let tip = CGPoint(x: position.x * size.width, y: position.y * size.height)
            let arrowPath = Path(CursorArrow.path(size: arrowHeight))
                .applying(CGAffineTransform(translationX: tip.x, y: tip.y))
            context.fill(arrowPath, with: .color(.white))
            context.stroke(arrowPath, with: .color(.black), lineWidth: max(1, arrowHeight * 0.06))
        }
        .allowsHitTesting(false)
    }

    private func fallbackBubbleRect(_ camera: CameraLayer, in size: CGSize) -> CGRect {
        let minDimension = min(size.width, size.height)
        let bubbleSize = minDimension * camera.size / 100
        let center = CGPoint(x: size.width * camera.x / 100, y: size.height * camera.y / 100)
        return CGRect(x: center.x - bubbleSize / 2, y: center.y - bubbleSize / 2,
                       width: bubbleSize, height: bubbleSize)
    }

    private func cameraShape(_ shape: CameraShape, in size: CGSize) -> AnyShape {
        switch shape {
        case .circle: AnyShape(Circle())
        case .rounded: AnyShape(RoundedRectangle(cornerRadius: min(size.width, size.height) * 0.2, style: .continuous))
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
        SwiftUI.TimelineView(.animation(paused: !isVisible)) { _ in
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
    private lazy var segmentation = PersonSegmentationLive(quality: .fast,
                                                            maxDownscaledDimension: 256,
                                                            ciContext: ciContext)

    /// Pulls the current frame from `output` (`nil` if none is available yet at
    /// `currentTime` — a normal, silent no-op, not an error) and, if not already busy
    /// compositing a previous frame, composites and publishes it. Mask recomputed every
    /// other frame (matches the live bubble's own throttling), reused otherwise.
    func tick(output: AVPlayerItemVideoOutput, currentTime: CMTime, background: CameraBackgroundEffect) {
        guard !isProcessing else { return }
        guard background != lastBackground || output.hasNewPixelBuffer(forItemTime: currentTime) else { return }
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
    var videoCornerRadius: CGFloat = 0
    var zoomScale: CGFloat = 1
    var zoomOffset: CGPoint = .zero

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = videoCornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        playerLayer.cornerRadius = zoomScale == 1 ? videoCornerRadius : 0
        playerLayer.cornerCurve = .continuous
        playerLayer.masksToBounds = true
        playerLayer.frame = CGRect(x: bounds.midX - bounds.width * zoomScale / 2 + zoomOffset.x,
                                   y: bounds.midY - bounds.height * zoomScale / 2 - zoomOffset.y,
                                   width: bounds.width * zoomScale, height: bounds.height * zoomScale)
        CATransaction.commit()
    }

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
        layer?.addSublayer(playerLayer)
        playerLayer.videoGravity = .resizeAspectFill
    }
}

struct PlayerLayerView: NSViewRepresentable {
    let player: AVPlayer
    /// Defaults to `.resizeAspectFill` (the camera bubble's desired "crop to fill the
    /// shape" look); `videoLayer(layout:)` overrides it to `.resizeAspect` for the screen
    /// video, where the geometry is designed to make cropping unnecessary (and undesired
    /// if it ever did happen — see `PreviewPlayerView.body`'s doc comment on `outputFrame`).
    var videoGravity: AVLayerVideoGravity = .resizeAspectFill
    /// Rounds the `AVPlayerLayer` itself (`cornerRadius`/`masksToBounds` set directly on
    /// the layer, not just a SwiftUI `.clipShape` mask layered on top of it). An
    /// `AVPlayerLayer` composites actively-decoded video through its own render path —
    /// on some GPU/driver configurations that path does not reliably respect an
    /// externally-applied `CALayer.mask`, so `videoLayer(layout:)`'s `.clipShape` alone
    /// was silently failing to round live video during playback even though it rounds a
    /// static/placeholder frame correctly (verified via `ImageRenderer` snapshots, which
    /// don't exercise the live hardware-decode path — see `PreviewRadiusSnapshotTests`).
    /// Setting `cornerRadius` on the layer itself clips in the SAME compositing pass as
    /// the video content, which is the standard reliable fix. Defaults to 0 (no rounding,
    /// matching prior behavior) — only the screen-video layer opts in.
    var cornerRadius: CGFloat = 0
    var zoomScale: CGFloat = 1
    var zoomOffset: CGPoint = .zero

    func makeNSView(context: Context) -> PlayerLayerHostView {
        let view = PlayerLayerHostView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = videoGravity
        view.videoCornerRadius = cornerRadius
        view.zoomScale = zoomScale
        view.zoomOffset = zoomOffset
        view.needsLayout = true
        return view
    }

    func updateNSView(_ nsView: PlayerLayerHostView, context: Context) {
        if nsView.playerLayer.player !== player {
            nsView.playerLayer.player = player
        }
        nsView.playerLayer.videoGravity = videoGravity
        nsView.videoCornerRadius = cornerRadius
        nsView.zoomScale = zoomScale
        nsView.zoomOffset = zoomOffset
        nsView.needsLayout = true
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
