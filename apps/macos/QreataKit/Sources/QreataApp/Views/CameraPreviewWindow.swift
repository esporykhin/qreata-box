import AppKit
import AVFoundation
import CoreImage
import CoreVideo
import EditModel
import IOSurface
import Recorder
import RenderEngine
import SwiftUI

/// Floating circular camera bubble shown while recording with the camera enabled — mirrors
/// the classic screen-recorder "talking head" overlay. Lives outside the menu-bar popover
/// (an `NSPanel`, not SwiftUI) so it can float above every other window and space.
///
/// IMPORTANT: this panel belongs to our own app bundle, so `ScreenTrackRecorderLive`'s
/// whole-application exclusion (`SCContentFilter(display:excludingApplications:exceptingWindows:)`,
/// see `resolveOwnApplication()` there) keeps it out of the recorded video automatically —
/// no bubble-specific capture logic is needed here. This also covers the case where the
/// panel is created *after* recording already started (it always is — the bubble only
/// appears once recording begins), which a per-window exclusion snapshot taken once at
/// stream setup could not.
///
/// Also owns a second, sibling panel (`presentHUD`) for the "camera OFF" case: same
/// pause/stop/cancel controls, floating standalone with no video, shown/hidden through
/// `RecorderViewModel.recordingHUDPresenter` independently of the camera bubble above.
///
/// `Live`-ish: excluded from the coverage gate as a thin AppKit/AVFoundation IO wrapper
/// with no fake seam to unit test against (same rationale as the `*Live` recorder types).
@MainActor
final class CameraPreviewWindowController {
    private static let diameter: CGFloat = 180
    private static let margin: CGFloat = 24
    private static let hudSize = NSSize(width: 360, height: 60)
    /// Gap between the bottom of the circle and the top of the controls pill (Defect B —
    /// the pill now lives BELOW the circle, in its own panel-space, instead of being drawn
    /// inside it and clipped by the circular mask).
    private static let pillGap: CGFloat = 8
    private static let pillHeight: CGFloat = 40
    /// Size of the actual live camera surface. Screen recordings use the compact round
    /// bubble; camera-only recordings replace it with a large canvas in the chosen ratio.
    private var previewSize = NSSize(width: diameter, height: diameter)
    private var isCameraOnlyCanvas = false

    /// Weak: this controller is retained by `QreataApp` for the app's lifetime; the view
    /// model isn't retained back the other way to avoid a cycle. Wired once in
    /// `QreataApp.init`, right after both exist.
    weak var viewModel: RecorderViewModel?

    private var panel: NSPanel?
    /// The panel's whole content view — sized to the bounding box of circle + pill, never
    /// clipped, and NEVER torn down/rebuilt while the bubble is showing. Hosts both
    /// `circleContainerView` and `pillHostingView` as permanent sibling subviews so neither
    /// the hover tracking area (installed on this view) nor the pill can be orphaned by an
    /// effect-driven content-layer swap (see `rebuildContentLayer()` — Defect A).
    private var contentContainerView: HoverTrackingView?
    /// The masked circular sub-view that hosts ONLY the video content layer
    /// (`previewLayer`/`effectLayer`). `rebuildContentLayer()` swaps sublayers of THIS
    /// view's layer, never of `contentContainerView`'s — so it can never touch the pill.
    private var circleContainerView: NSView?
    private var pillHostingView: NSHostingView<RecordingPillView>?
    private var isBubbleVisible = false

    private var hudPanel: NSPanel?
    private var privacyWindow: NSWindow?
    private var openingPrivacy = false

    // MARK: - Background picker (Bug: pill's background control unusable)
    //
    // The hover pill's background-switcher control used to just cycle through Нет →
    // Размытие → Цвет → Нет on every click, with no way to see or pick a specific option —
    // user report: «в кружке, там где выбор фона - невозможно пользоваться. Ни кликнуть
    // нормально, ни выбрать, все обрезается и т.д.». Root cause of the "обрезается" half:
    // any expanded control here would have had to live INSIDE `contentContainerView`
    // (the bubble panel's own content view), which is sized to exactly the circle+pill
    // bounding box — anything wider/taller than that box would be clipped by the panel's
    // own bounds, the same class of bug Defect B already fixed for the pill itself. Fixed
    // by giving the picker its OWN small borderless `NSPanel`, anchored to the bubble panel
    // but entirely independent of its bounds — it can be any size without ever being cut
    // off by anything.
    private var backgroundPickerPanel: NSPanel?
    private var backgroundPickerHostingView: NSHostingView<BackgroundPickerView>?
    private var isBackgroundPickerVisible = false
    /// Closes the picker on any click outside it — the standard "popover" dismissal
    /// behavior; installed only while the picker is showing (`showBackgroundPicker()`) and
    /// removed the moment it hides, so it never leaks a global monitor for the rest of the
    /// bubble's lifetime.
    private var backgroundPickerClickMonitor: Any?

    // MARK: - Tools menu
    //
    // Same reasoning as the background picker: the dropdown is wider and taller than the
    // bubble+pill box, so it lives in its own anchored panel instead of being clipped by it.
    private var toolsMenuPanel: NSPanel?
    private var toolsMenuClickMonitor: Any?

    // MARK: - Virtual-background compositor
    //
    // Every frame — whether `effect` is set or `nil` — comes from `updateFrame(_:)` (fed by
    // `CameraTrackRecorderLive.previewFrameHandler` via `SessionHandleLive`/
    // `RecorderViewModel.cameraFrameSink`, ultimately `CameraSessionHubLive`'s single
    // always-attached `AVCaptureVideoDataOutput`). When `effect` is non-nil, the frame is
    // composited through the SAME `CameraEffectCompositor` math `RenderLoopLive` uses for
    // export, so the live bubble and the exported video never visibly disagree; when `effect`
    // is `nil`, the downscaled frame is displayed AS-IS (no mask, no Vision, no compositing
    // cost) — see `updateFrame(_:)`'s doc comment.
    //
    // ROOT CAUSE this replaced (Bug: toggling the bubble background killed the recording):
    // this used to switch between TWO capture-graph topologies — a plain
    // `AVCaptureVideoPreviewLayer(session:)` for "no effect" and this compositor path for an
    // active effect — and `rebuildContentLayer()` constructed/released that preview layer on
    // every toggle, INCLUDING mid-recording. Attaching (or releasing) a preview layer
    // reconfigures the capture graph exactly like `addOutput`/`removeOutput` does, and
    // AVFoundation responds to an in-flight graph reconfiguration by finalizing whatever
    // `AVCaptureMovieFileOutput` is currently writing — a live repro
    // (`~/Library/Logs/Qreata/qreata.log`) caught `performCycleBackground: nil -> blur(0.7)`
    // immediately followed by an unrequested `didFinishRecordingTo`, cutting a ~22s take to
    // 6.96s. There is now exactly ONE render path, driven entirely off the hub's video-data
    // output frames, so an effect toggle never touches `AVCaptureSession` at all — see
    // `CaptureGraphLock` (Recorder module) for the structural backstop against a future
    // regression here.

    /// The effect chosen for this bubble session — read once, at `show(session:)` time,
    /// from `viewModel.cameraBackground`; not re-read while showing (the setup screen
    /// where it's chosen is gone by the time recording is live).
    private var effect: CameraBackgroundEffect?
    /// Hosts the composited frame (an IOSurface-backed `CVPixelBuffer`'s contents, no
    /// `CGImage`) when `effect != nil`; replaces `previewLayer` in that case (see
    /// `show(session:)`).
    private var effectLayer: CALayer?
    /// Simple backpressure: `updateFrame` drops a frame outright rather than queuing if
    /// the previous one is still being composited — a live 30fps camera feed producing
    /// frames faster than Vision segmentation can keep up must never build an unbounded
    /// backlog.
    ///
    /// Bulletproofing: a live repro (a second `AVCaptureSession` opened elsewhere on the
    /// same camera, starving this one) showed this flag CAN get stuck `true` forever if the
    /// background work that's supposed to clear it never completes — not a crash, a hang
    /// (Vision/`CIContext` blocked on a starved capture graph). Two independent nets catch
    /// that: `stallWatchdogTimer`'s periodic `forceResetStuckBusyFlagIfNeeded()` below, and
    /// every exit of the background closure in `updateFrame(_:)` going through one `defer`
    /// so a future edit adding an early return can't silently reintroduce the leak.
    private var isProcessingFrame = false
    /// When `isProcessingFrame` last flipped `true` — used by the watchdog to detect "stuck
    /// busy" (background work that started but never finished) versus the normal, brief
    /// true-then-false of a healthy frame.
    private var processingStartedAt: Date?
    /// Vision segmentation is throttled — real-time person segmentation on every single
    /// frame is unnecessary for a small bubble and wastes CPU — and, since the perf fix
    /// below, computed fully OFF the display critical path; every frame in between (and
    /// any frame whose recompute hasn't finished yet) reuses this cached mask.
    private var lastMask: CIImage?
    private var frameIndex = 0
    /// `true` while a Vision segmentation recompute is in flight on `frameProcessingQueue`
    /// — guards against queuing a second one before the first finishes (Vision itself is
    /// the slow part; overlapping calls would only make each other slower, not the mask
    /// fresher). Frame COMPOSITING never waits on this — see `updateFrame`'s doc comment.
    private var isMaskRecomputing = false
    /// How often (in ACCEPTED frames, i.e. after the 30fps cap) to kick a fresh Vision
    /// segmentation recompute — every 4th accepted frame is roughly a 7.5Hz mask refresh
    /// at a steady 30fps bubble, which is imperceptible for a slow-moving person/background
    /// boundary while cutting Vision's CPU share to a quarter of running it every frame.
    /// Larger than the previous "every other frame" throttle because recompute is now
    /// decoupled from display (this only trades mask FRESHNESS for CPU, not frame smoothness)
    /// — NOT re-measured against a live camera by this change (see PR notes: mask/composite/
    /// delivered/displayed numbers must be confirmed from `~/Library/Logs/Qreata/qreata.log`
    /// after a real recording), so treat this constant as the first thing to tune if the
    /// mask visibly lags a fast-moving subject.
    private static let maskRecomputeFrameInterval = 4
    private let frameProcessingQueue = DispatchQueue(label: "camera.preview.compositor")
    /// Separate serial queue for Vision segmentation recomputes — deliberately NOT the
    /// same queue as `frameProcessingQueue`. If mask recompute ran on `frameProcessingQueue`
    /// itself (even dispatched as a distinct work item, after this frame's composite), it
    /// would still be a SERIAL queue: the next incoming frame's downscale/composite would
    /// queue up BEHIND the in-flight Vision call and inherit its latency anyway, just via
    /// queue contention instead of the `isProcessingFrame` busy-flag. Running Vision on its
    /// own queue lets it execute truly concurrently with frame compositing, so a slow
    /// recompute delays only the MASK's freshness, never a frame's display.
    private let maskQueue = DispatchQueue(label: "camera.preview.mask")
    private let ciContext: CIContext = {
        if let device = MTLCreateSystemDefaultDevice() { return CIContext(mtlDevice: device) }
        return CIContext()
    }()

    // MARK: - Perf: composite at display resolution, not camera resolution
    //
    // Confirmed root cause of "оч сильно лагает и тормозит видео в кружке при включённых
    // блюре или замене фона": the whole mask+blur+blend pipeline used to run at the
    // camera's FULL capture resolution (e.g. 1080p+) even though the result is only ever
    // displayed in a ~180pt circle — measured mask 11-16ms + composite 18-33ms per frame,
    // ~25-30fps at best, with a fresh `CGImage` allocated on the main thread every frame.
    // Fixed by downscaling the incoming frame to the bubble's own pixel size BEFORE any of
    // that work (~10x fewer pixels through Vision/Core Image), and by rendering the result
    // into a reused `CVPixelBuffer` whose IOSurface is assigned to `effectLayer.contents`
    // directly — no per-frame `CGImage`/CPU copy at all.

    /// The bubble's target PIXEL size (points × the panel's backing scale factor),
    /// computed once per `show(session:)` — every downstream buffer (downscale pool,
    /// display pool) is sized to this, not the camera's native resolution.
    private var bubblePixelSize = CameraPreviewWindowController.diameter * 2
    /// Owns the downscale/display `CVPixelBufferPool`s — a plain (non-`@MainActor`) class,
    /// like `PersonSegmentationLive`, since it's always driven from `frameProcessingQueue`
    /// (one serial queue = safe mutation without actor isolation), never from the main
    /// actor directly.
    private let bubbleRenderer = BubbleFrameRenderer()
    /// Explicit 30fps cap on top of the existing drop-if-busy backpressure
    /// (`isProcessingFrame`) — some cameras (e.g. Continuity Camera) deliver well above
    /// 30fps, and there's no point compositing faster than the bubble can ever visibly
    /// update.
    private var lastAcceptedFrameAt: Date?
    private static let previewFrameInterval: TimeInterval = 1.0 / 30.0
    /// `.fast` quality AND a smaller Vision input cap (200px long side, vs. the type's own
    /// 384px default) — this is the LIVE preview path; a slightly softer mask edge is a
    /// fair trade for staying smooth on a 30fps feed (Defect C). The 384px default was
    /// sized for full recording-quality segmentation; at the bubble's own ~360px diameter
    /// it was barely downscaling Vision's input at all. 200px keeps the same "mask is
    /// low-frequency, upscaling it back is visually free" reasoning `PersonSegmentationLive`
    /// already documents, just applied more aggressively for a UI element this small.
    /// Export (`RenderLoopLive`) and the editor's scrub preview (`PreviewPlayerView`) keep
    /// `PersonSegmentationLive`'s own defaults (`.balanced`, 384px) — this instance's
    /// choices have no effect on them.
    private let segmentation = PersonSegmentationLive(quality: .fast, maxDownscaledDimension: 200)
    /// Per-frame timing counters (Defect C diagnosability) — logged every 60 frames rather
    /// than every frame so `~/Library/Logs/Qreata/qreata.log` gets a steady trickle of
    /// numbers instead of a flood.
    private var perfFrameCount = 0
    /// Mask timing is now tallied SEPARATELY from the per-displayed-frame counters below —
    /// recompute no longer happens once per displayed frame (it's decoupled, see
    /// `updateFrame`'s doc comment), so `perfMaskMillis / perfMaskRecomputeCount` (not
    /// `/ perfFrameCount`) is the right average of "how long did an actual Vision call
    /// take", and `perfMaskRecomputeCount` itself is useful signal (how often a recompute
    /// actually completed within the window vs. `maskRecomputeFrameInterval`'s target).
    private var perfMaskMillis: Double = 0
    private var perfMaskRecomputeCount = 0
    private var perfCompositeMillis: Double = 0
    /// Frame-arrival vs. frame-DISPLAY counters for the same periodic perf line — added
    /// alongside the stall watchdog so a stall (or the busy-flag force-reset) is
    /// attributable from the log: `delivered` counts every `updateFrame(_:)` call while the
    /// bubble is visible (i.e. the camera session is still feeding us at all), `displayed`
    /// counts only the ones that actually made it through compositing onto `effectLayer` —
    /// a growing `delivered - displayed` gap without a stall means we're dropping frames
    /// under normal backpressure; a `delivered` count that stops climbing means the CAMERA
    /// SESSION itself stalled (the actual "second AVCaptureSession starves this one" bug).
    private var perfFramesDelivered = 0
    private var perfFramesDisplayed = 0
    /// Diagnosability (user smoke feedback: "background doesn't apply" reports were hard
    /// to root-cause from the log alone) — reset whenever `effect` changes, set once the
    /// first composited frame for the CURRENT effect actually lands in `effectLayer`, so
    /// `~/Library/Logs/Qreata/qreata.log` shows whether compositing is even running, not
    /// just whether the effect was selected.
    private var hasLoggedFirstEffectFrame = false

    // MARK: - Frame-stall watchdog
    //
    // Defensive layer added after a live incident: the launcher's self-preview opened a
    // second `AVCaptureSession` on the same physical camera and starved this recording
    // session, so the bubble silently froze on its last good frame — nothing in this class
    // told the user the picture had gone stale. The fix here does not (and cannot, from
    // this file alone) address the starvation itself; it makes sure that WHENEVER frames
    // stop arriving — for this reason or any other future one — the user sees it instead of
    // trusting a frozen picture.

    /// Last time `updateFrame(_:)` was called while the bubble was visible, updated at the
    /// TOP of that method (before the effect/backpressure guard) so this reflects the
    /// camera session actually delivering frames, not just this class managing to display
    /// one — the `AVCaptureVideoPreviewLayer` path (`effect == nil`) never calls into the
    /// compositor at all, but still shares the same upstream session, so watching arrival
    /// here catches a stall on both paths.
    private var lastFrameActivityAt: Date?
    private var isStallIndicatorShowing = false
    private var stallWatchdogTimer: DispatchSourceTimer?
    private var stallBadgeView: NSHostingView<StallBadgeView>?
    /// Frames stop being "fresh" after this long with no activity — chosen per the
    /// coordinator's spec (2s is well past any single dropped frame or GC pause, but fast
    /// enough that the user isn't staring at a stale picture for long before finding out).
    private static let stallThreshold: TimeInterval = 2.0
    /// How long `isProcessingFrame` is allowed to stay `true` before the watchdog assumes
    /// the background work hung and force-clears it rather than permanently dropping every
    /// frame after it.
    private static let busyFlagStuckThreshold: TimeInterval = 1.5

    /// Shows the bubble wired to `session`, or hides it when `session` is `nil`. Safe to
    /// call repeatedly (e.g. on every phase change) — it no-ops when already in the
    /// requested state.
    func present(session: AVCaptureSession?) {
        guard let session else {
            hide()
            return
        }
        show(session: session)
    }

    /// Brings whichever surface is currently representing the live recording — the camera
    /// bubble, or (camera off) the standalone HUD pill — frontmost without stealing key
    /// focus. Used by `StatusItemController`: while recording, clicking the menu-bar icon
    /// must never reopen the main window (see `AppDelegate`'s `phaseCancellable`
    /// auto-hide-on-recording behavior) — the bubble/HUD is already the whole UI at that
    /// point, so a click just re-surfaces it if some other window is currently covering it.
    /// A no-op when neither is showing (shouldn't happen while actually recording, but
    /// guards against the race between `phase` flipping and the presenter callbacks firing).
    func bringToFront() {
        if isBubbleVisible {
            panel?.orderFrontRegardless()
        } else {
            hudPanel?.orderFrontRegardless()
        }
    }

    /// Standalone floating controls pill for the "camera OFF" case — no video to bubble,
    /// so the pause/stop/cancel controls float on their own instead of appearing on hover
    /// over a bubble. Skips showing when the camera bubble is already up (it carries the
    /// same controls via its own hover pill) so the two never stack.
    func presentHUD(_ show: Bool) {
        guard show else {
            hudPanel?.orderOut(nil)
            hideToolsMenu()
            privacyWindow?.close(); privacyWindow = nil
            return
        }
        guard !isBubbleVisible, let viewModel else { return }
        let panel = hudPanel ?? makeHUDPanel(with: viewModel)
        hudPanel = panel
        positionBottomRight(panel, size: Self.hudSize)
        panel.orderFrontRegardless()
    }

    /// `session` is accepted (and required by `present(session:)`'s public shape, which
    /// `CameraTrackRecorderLive.previewAttachment` feeds a real session into) but
    /// deliberately NOT stored — this bubble no longer builds anything off the
    /// `AVCaptureSession` directly (no `AVCaptureVideoPreviewLayer`), only off frames handed
    /// to `updateFrame(_:)`. Keeping the parameter (rather than dropping it) preserves the
    /// "there IS a live session" signal in the call site even though this method has no use
    /// for it itself.
    private func show(session: AVCaptureSession) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        isBubbleVisible = true
        isCameraOnlyCanvas = viewModel?.recordingMode == .cameraOnly
        previewSize = desiredPreviewSize()
        effect = viewModel?.cameraBackground
        resetEffectState()
        let scale = panel.screen?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        bubblePixelSize = min(previewSize.width, previewSize.height) * scale
        FileLog.log("CameraPreviewWindowController.show: effect=\(Self.describe(effect))")

        rebuildContentLayer()
        ensurePillHostingView()
        layoutPanel()
        panel.orderFrontRegardless()
        // Always visible while recording: Stop must never depend on discovering a hover.
        setPillVisible(true, animated: false)

        lastFrameActivityAt = nil
        setStallIndicatorVisible(false)
        startStallWatchdog()
    }

    /// Applies a new effect to the already-showing bubble: only resets compositor
    /// throttling state (mask cache, frame counters) so the next frame recomputes a fresh
    /// mask rather than reusing one from the old effect — see `rebuildContentLayer()`'s doc
    /// comment for why this NO LONGER touches the content layer or the capture session at
    /// all (that's the whole point of the fix). A no-op when the bubble isn't currently
    /// shown, or the effect isn't actually changing.
    private func setEffect(_ newEffect: CameraBackgroundEffect?) {
        guard isBubbleVisible, effect != newEffect else { return }
        effect = newEffect
        resetEffectState()
    }

    private func resetEffectState() {
        lastMask = nil
        frameIndex = 0
        isProcessingFrame = false
        isMaskRecomputing = false
        hasLoggedFirstEffectFrame = false
    }

    // MARK: - Background picker (implementation)

    /// Bound to the hover pill's background-switcher button — opens the picker if it's
    /// closed, closes it if it's already open (a plain toggle, matching how the pill's own
    /// pause/stop/etc. buttons behave).
    private func performToggleBackgroundPicker() {
        if isBackgroundPickerVisible {
            hideBackgroundPicker()
        } else {
            showBackgroundPicker()
        }
    }

    /// Builds (or reuses) the picker's own small borderless panel and shows it anchored to
    /// the bubble panel, sized to its SwiftUI content's natural fitting size — never clipped
    /// by anything, since it's a top-level window of its own.
    private func showBackgroundPicker() {
        guard let bubblePanel = panel else { return }
        let hosting: NSHostingView<BackgroundPickerView>
        if let existing = backgroundPickerHostingView {
            hosting = existing
            hosting.rootView = makeBackgroundPickerView()
        } else {
            hosting = NSHostingView(rootView: makeBackgroundPickerView())
            backgroundPickerHostingView = hosting
        }

        let pickerPanel = backgroundPickerPanel ?? makeBackgroundPickerPanel(hosting: hosting)
        backgroundPickerPanel = pickerPanel

        let size = hosting.fittingSize
        hosting.frame = NSRect(origin: .zero, size: size)
        pickerPanel.setContentSize(size)
        positionBackgroundPicker(pickerPanel, anchorTo: bubblePanel, size: size)
        pickerPanel.orderFrontRegardless()
        isBackgroundPickerVisible = true
        installBackgroundPickerClickMonitor()
    }

    private func hideBackgroundPicker() {
        guard isBackgroundPickerVisible else { return }
        backgroundPickerPanel?.orderOut(nil)
        isBackgroundPickerVisible = false
        removeBackgroundPickerClickMonitor()
    }

    private func makeBackgroundPickerView() -> BackgroundPickerView {
        BackgroundPickerView(current: effect) { [weak self] newEffect in
            self?.applyBackgroundSelection(newEffect)
        }
    }

    /// Selecting an option in the picker applies it immediately (both the live compositor,
    /// via `setEffect(_:)`, and `RecorderViewModel.cameraBackground` so the recorded
    /// project's initial `cameraLayer.background` carries the final choice) and refreshes
    /// the picker's own checkmark in place — the picker deliberately stays open after a
    /// selection (closed only by clicking outside it, or the toggle button again) so
    /// switching between a couple of options doesn't mean reopening the picker every time.
    private func applyBackgroundSelection(_ newEffect: CameraBackgroundEffect?) {
        FileLog.log("CameraPreviewWindowController.applyBackgroundSelection: \(Self.describe(effect)) -> \(Self.describe(newEffect))")
        setEffect(newEffect)
        viewModel?.setCameraBackground(newEffect)
        backgroundPickerHostingView?.rootView = makeBackgroundPickerView()
    }

    /// Flat light panel per Theme.Launcher's web canon (`#F7F3EE` background, white cards,
    /// `#191919` text, `#F43F5E` accent, 16pt radius, no gradients) — deliberately styled
    /// like the rest of the launcher's flat UI, not the bubble's own dark hover pill, since
    /// this is effectively a mini settings surface, not a video overlay control.
    private func makeBackgroundPickerPanel(hosting: NSHostingView<BackgroundPickerView>) -> NSPanel {
        let pickerPanel = NSPanel(contentRect: .zero,
                                   styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered,
                                   defer: false)
        pickerPanel.isOpaque = false
        pickerPanel.backgroundColor = .clear
        pickerPanel.hasShadow = true
        pickerPanel.level = .floating
        pickerPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        pickerPanel.contentView = hosting
        return pickerPanel
    }

    /// Anchors the picker directly adjacent to the bubble panel — above/below/left/right,
    /// whichever side actually has room (the bubble can be dragged anywhere via
    /// `isMovableByWindowBackground`, so it's never safe to assume "above" always fits —
    /// root cause of the "выбор фона... появляется где-то хуй пойми где" report when the
    /// bubble sat close to a screen edge) — then clamped fully on-screen. All the actual
    /// math lives in `BackgroundPickerPlacement.origin(...)`, a pure function with no
    /// AppKit dependency, unit-tested independently including edge-of-screen cases; this
    /// method only converts AppKit types (`NSPanel`/`NSScreen`) to/from the plain
    /// `CGRect`/`CGSize`/`CGPoint` that function takes. Falls back to the bubble's own
    /// origin when it isn't yet associated with any screen (shouldn't happen in
    /// practice — `showBackgroundPicker()` only runs while the bubble is already
    /// on-screen — but keeps this total rather than a no-op).
    private func positionBackgroundPicker(_ pickerPanel: NSPanel, anchorTo bubblePanel: NSPanel, size: NSSize) {
        guard let screenFrame = bubblePanel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else {
            pickerPanel.setFrameOrigin(bubblePanel.frame.origin)
            return
        }
        let origin = BackgroundPickerPlacement.origin(bubbleFrame: bubblePanel.frame,
                                                       pickerSize: size,
                                                       screenVisibleFrame: screenFrame)
        pickerPanel.setFrameOrigin(origin)
    }

    private func installBackgroundPickerClickMonitor() {
        removeBackgroundPickerClickMonitor()
        backgroundPickerClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.hideBackgroundPicker()
        }
    }

    private func removeBackgroundPickerClickMonitor() {
        if let backgroundPickerClickMonitor {
            NSEvent.removeMonitor(backgroundPickerClickMonitor)
        }
        backgroundPickerClickMonitor = nil
    }

    /// Builds the bubble's ONE content layer, once — called by `show(session:)` (first
    /// display) only. `setEffect(_:)` (mid-recording effect toggle) deliberately does NOT
    /// call this anymore: it only needs to reset compositor state (`resetEffectState()`),
    /// because the same `effectLayer` renders both "no effect" and an active effect (see
    /// this type's "Virtual-background compositor" doc comment) — there is no longer a
    /// second capture-graph-touching layer type to swap in.
    ///
    /// Defect A fix (still true, kept for the historical record): this used to wipe EVERY
    /// sublayer of the panel's content view (`panel.contentView?.layer?.sublayers?.forEach
    /// { $0.removeFromSuperlayer() }`), which silently detached the pill's own backing layer
    /// (a subview of that same content view) with no code path that ever re-added it. Fixed
    /// by only ever touching the one layer THIS method owns (`effectLayer`), added to a
    /// dedicated masked `circleContainerView` that holds nothing else — never the shared
    /// container that also hosts the pill.
    private func rebuildContentLayer() {
        guard let circleContainerView, effectLayer == nil else { return }
        let layer = CALayer()
        layer.frame = CGRect(origin: .zero, size: previewSize)
        layer.contentsGravity = .resizeAspectFill
        circleContainerView.layer?.addSublayer(layer)
        effectLayer = layer
    }

    private nonisolated static func describe(_ effect: CameraBackgroundEffect?) -> String {
        switch effect {
        case .none: "nil"
        case .blur(let intensity): "blur(\(intensity))"
        case .color(let hex): "color(\(hex))"
        }
    }

    /// Receives one live BGRA frame from the camera (`RecorderViewModel.cameraFrameSink`,
    /// ultimately `CameraTrackRecorderLive.previewFrameHandler`) and, when a virtual-
    /// background effect is active, composites and displays it. A no-op whenever there's
    /// no effect (the `AVCaptureVideoPreviewLayer` path handles that case on its own,
    /// directly off the capture session) or the bubble isn't currently shown.
    ///
    /// Compositing runs on `frameProcessingQueue`, not here — Vision segmentation is not
    /// free, and this is called from `updateFrame`'s caller at up to the camera's full
    /// frame rate. Any failure along the way (Vision finds no person, `CIContext` fails to
    /// render) degrades to showing the raw frame rather than dropping it, matching
    /// `RenderLoopLive`'s own error-resilience policy for this effect.
    ///
    /// Perf fix (mask off the critical path): every frame used to composite with WHATEVER
    /// mask `recomputeMask` decided on for THAT frame — meaning one frame in every pair paid
    /// Vision's full cost (measured 7-23ms) synchronously before that frame could display at
    /// all. Combined with composite's own cost, a recompute frame's total (mask+composite)
    /// could exceed the 33ms/frame budget a 30fps bubble has, and `isProcessingFrame`
    /// backpressure would then drop the NEXT frame outright while still "busy" — exactly
    /// the `delivered=131 displayed=60` pattern from a live repro. Now every frame composites
    /// immediately against `lastMask` (whatever's cached, however old) and displays without
    /// ever waiting on Vision; a fresh mask is recomputed separately, on its own cadence
    /// (`maskRecomputeFrameInterval`), and simply overwrites `lastMask` for FUTURE frames once
    /// it finishes — "a late mask reuses the previous one rather than delaying the frame."
    func updateFrame(_ pixelBuffer: CVPixelBuffer) {
        guard isBubbleVisible else { return }
        // Arrival tracking for the stall watchdog — deliberately BEFORE the effect/
        // backpressure guard below, so this reflects the upstream camera session actually
        // delivering frames at all, not just this method managing to composite one. See
        // `lastFrameActivityAt`'s doc comment.
        lastFrameActivityAt = Date()
        perfFramesDelivered += 1

        // Explicit 30fps cap (on top of `isProcessingFrame` backpressure below) — some
        // cameras deliver well above 30fps, which is wasted work for a bubble that never
        // visibly updates faster than that.
        let now = Date()
        if let lastAcceptedFrameAt, now.timeIntervalSince(lastAcceptedFrameAt) < Self.previewFrameInterval {
            return
        }

        // No `let effect` unwrap here anymore — `effect == nil` ("no background") renders
        // through this SAME path now, just without a mask/Vision cost (see below). Only
        // `effectLayer` (built once by `rebuildContentLayer()` in `show(session:)`) and the
        // backpressure flag gate whether a frame is accepted.
        guard let layer = effectLayer, !isProcessingFrame else { return }
        let effect = self.effect
        lastAcceptedFrameAt = now
        isProcessingFrame = true
        processingStartedAt = Date()
        frameIndex += 1
        // Only kick a Vision recompute if an effect is actually active — "no background"
        // never needs a person/background mask at all, so skip Vision entirely rather than
        // computing a mask nothing will use. Also only if one isn't already in flight —
        // Vision itself is the slow part, so an overlapping second call would just contend
        // with the first, not produce a fresher mask any sooner.
        let shouldRecomputeMask = effect != nil && !isMaskRecomputing
            && (lastMask == nil || frameIndex.isMultiple(of: Self.maskRecomputeFrameInterval))
        if shouldRecomputeMask { isMaskRecomputing = true }
        // None of `CVPixelBuffer`, `CameraBackgroundEffect`, `PersonSegmentationLive`, or
        // `CALayer` are `Sendable` — bundled into one `@unchecked Sendable` box (this
        // method's own guards establish nothing else touches them concurrently) so the
        // background closure below can capture them without a pile of individual opt-outs.
        // `maskQueue` is grabbed here (on the main actor, where this stored property lives)
        // rather than read as `self?.maskQueue` inside the background closure below — this
        // type is `@MainActor`-isolated, so reading one of its stored properties from a
        // non-isolated queue would itself be an actor-isolation violation. `DispatchQueue`
        // is `Sendable`, so it rides along in the same box as everything else here.
        let input = UncheckedSendableBox((pixelBuffer: pixelBuffer, effect: effect,
                                          cachedMask: lastMask, seg: segmentation, layer: layer,
                                          renderer: bubbleRenderer, targetSize: bubblePixelSize,
                                          maskQueue: maskQueue))
        let context = ciContext

        frameProcessingQueue.async { [weak self] in
            let (pixelBuffer, effect, cachedMask, seg, layer, renderer, targetSize, maskQueue) = input.value
            var compositeMillis: Double = 0
            var displayBuffer: CVPixelBuffer?

            // Bulletproofing (#2): EVERY exit from this closure — normal completion, or any
            // early return a future edit might add — goes through this one `defer`, so
            // `isProcessingFrame` can never leak `true` past the closure's lifetime. This
            // still can't save us from a true hang INSIDE `seg.mask(for:)` (a starved
            // capture session can block Vision indefinitely) — that residual case is what
            // `forceResetStuckBusyFlagIfNeeded()`'s periodic check on the main-actor side
            // is for, and it's why the mask recompute below is fully decoupled from this
            // `defer`/frame-display path rather than gating it.
            defer {
                let finalBuffer = displayBuffer
                let finalCompositeMillis = compositeMillis
                Task { @MainActor in
                    guard let self else { return }
                    self.isProcessingFrame = false
                    self.processingStartedAt = nil
                    if let finalBuffer, let surface = CVPixelBufferGetIOSurface(finalBuffer) {
                        // Zero-copy display: the composited frame's IOSurface goes straight
                        // onto the layer, no per-frame `CGImage`/CPU pixel copy at all.
                        layer.contents = surface.takeUnretainedValue()
                        layer.contentsScale = self.panel?.screen?.backingScaleFactor
                            ?? NSScreen.main?.backingScaleFactor ?? 2
                        self.lastFrameActivityAt = Date()
                        self.perfFramesDisplayed += 1
                        if !self.hasLoggedFirstEffectFrame {
                            self.hasLoggedFirstEffectFrame = true
                            FileLog.log("CameraPreviewWindowController.updateFrame: first composited frame displayed (effect=\(Self.describe(effect)))")
                        }
                    }
                    self.recordFramePerf(compositeMillis: finalCompositeMillis)
                }
            }

            // Perf fix: downscale to the bubble's own pixel size BEFORE mask/blur/composite
            // — everything below this point operates on a small (~360×360, not full camera
            // resolution) buffer. See this type's "Perf: composite at display resolution"
            // doc comment.
            guard let smallBuffer = renderer.downscale(pixelBuffer, targetSize: targetSize, context: context) else {
                return
            }

            // Composite THIS frame immediately with whatever mask is already cached — never
            // wait on a fresh Vision pass (see this method's doc comment). `cachedMask` may
            // be several frames stale; that's the intended trade. When `effect` is `nil`
            // ("no background"), skip the compositor entirely — the downscaled source frame
            // IS the display frame, no mask/blend cost at all.
            let compositeStart = CFAbsoluteTimeGetCurrent()
            let source = CIImage(cvPixelBuffer: smallBuffer)
            let composed = effect.map { CameraEffectCompositor.apply($0, to: source, mask: cachedMask) } ?? source
            displayBuffer = renderer.renderForDisplay(composed, context: context)
            compositeMillis = (CFAbsoluteTimeGetCurrent() - compositeStart) * 1000

            guard shouldRecomputeMask else { return }
            // Dispatched to `maskQueue` (NOT continued inline here) — this closure is about
            // to return, which fires the `defer` above and displays THIS frame immediately;
            // Vision's cost runs concurrently, on a different queue, and only ever updates
            // `lastMask` for FUTURE frames once it's done. See `maskQueue`'s doc comment for
            // why a separate queue (not just a separate work item on this one) is what
            // actually keeps frame display decoupled from Vision's latency.
            // `[weak self]` declared fresh on THIS closure (not relying on the outer
            // `frameProcessingQueue.async` closure's own weak capture) — capturing an
            // already-weak `self` binding across another concurrency boundary is exactly
            // the "captured var in concurrently-executing code" hazard the Swift 6 mode
            // flags as an error; a fresh weak capture at each boundary avoids it.
            maskQueue.async { [weak self] in
                let maskStart = CFAbsoluteTimeGetCurrent()
                let newMask = seg.mask(for: smallBuffer)
                let maskMillis = (CFAbsoluteTimeGetCurrent() - maskStart) * 1000
                if newMask == nil {
                    // Diagnosability: this is exactly the state a "фон не применяется"
                    // report looks like from the user's side — Vision found no person (bad
                    // lighting/framing) or the request itself failed. Logged every time a
                    // recompute comes back empty, not just once, since an intermittent
                    // failure (flickering effect) is itself useful signal.
                    FileLog.log("CameraPreviewWindowController.updateFrame: segmentation returned no mask (effect=\(Self.describe(effect)))")
                }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isMaskRecomputing = false
                    if let newMask { self.lastMask = newMask }
                    self.recordMaskPerf(maskMillis: maskMillis)
                }
            }
        }
    }

    /// Defect C diagnosability: accumulates per-DISPLAYED-frame composite timing and logs
    /// the average every 60 frames, so the next performance report has actual numbers
    /// instead of "feels laggy". Also reports the delivered-vs-displayed counters (see
    /// their doc comment) so a stall is attributable from this one line rather than needing
    /// to cross-reference the separate stall-detected log. Mask timing is tallied
    /// separately (`recordMaskPerf`) since recompute no longer happens once per displayed
    /// frame.
    private func recordFramePerf(compositeMillis: Double) {
        perfFrameCount += 1
        perfCompositeMillis += compositeMillis
        guard perfFrameCount >= 60 else { return }
        logPerfLine()
        perfFrameCount = 0
        perfCompositeMillis = 0
        perfFramesDelivered = 0
        perfFramesDisplayed = 0
    }

    /// Tallies one completed Vision recompute — decoupled from `recordFramePerf` because
    /// recompute now runs on its own cadence (`maskRecomputeFrameInterval`), not once per
    /// displayed frame. Does NOT reset the display-frame counters (`recordFramePerf` owns
    /// that); the two independently flush into the same log line via `logPerfLine()`
    /// whenever either side happens to trip its own count.
    private func recordMaskPerf(maskMillis: Double) {
        perfMaskMillis += maskMillis
        perfMaskRecomputeCount += 1
    }

    /// Shared by both perf counters above — logs the current averages and clears the mask
    /// side too, so a mismatched flush cadence between "60 displayed frames" and "however
    /// many recomputes happened in that span" never double-counts into the next line.
    private func logPerfLine() {
        let avgMask = perfMaskRecomputeCount > 0 ? perfMaskMillis / Double(perfMaskRecomputeCount) : 0
        let avgComposite = perfFrameCount > 0 ? perfCompositeMillis / Double(perfFrameCount) : 0
        FileLog.log(String(format: """
            CameraPreviewWindowController.perf: avg mask=%.2fms (n=%d recomputes) composite=%.2fms \
            over %d frames, delivered=%d displayed=%d
            """, avgMask, perfMaskRecomputeCount, avgComposite, perfFrameCount, perfFramesDelivered, perfFramesDisplayed))
        perfMaskMillis = 0
        perfMaskRecomputeCount = 0
    }

    // MARK: - Frame-stall watchdog (implementation)

    /// Ticks every 0.5s while the bubble is showing: checks both the frame-arrival stall
    /// (#1) and the stuck-busy-flag safety net (#2). One timer instead of two so both
    /// checks share a cadence and there's a single place that runs while the bubble is up.
    private func startStallWatchdog() {
        stallWatchdogTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 0.5, repeating: 0.5)
        timer.setEventHandler { [weak self] in
            self?.checkForStall()
            self?.forceResetStuckBusyFlagIfNeeded()
        }
        timer.resume()
        stallWatchdogTimer = timer
    }

    private func stopStallWatchdog() {
        stallWatchdogTimer?.cancel()
        stallWatchdogTimer = nil
        lastFrameActivityAt = nil
        setStallIndicatorVisible(false)
    }

    /// Logs once per stall (on the false→true transition — never spammed every 0.5s while
    /// the stall continues) and keeps the visible dim+badge indicator in sync with current
    /// state, in both directions: it clears itself the moment frames resume, same as it set
    /// itself, with no separate "recovered" log needed (the absence of further stall
    /// warnings already says that).
    private func checkForStall() {
        guard isBubbleVisible, let lastFrameActivityAt else { return }
        let elapsed = Date().timeIntervalSince(lastFrameActivityAt)
        let isStalled = elapsed > Self.stallThreshold
        if isStalled, !isStallIndicatorShowing {
            FileLog.log(String(format: "CameraPreviewWindowController: frame stall detected (%.1fs since last frame)", elapsed))
        }
        setStallIndicatorVisible(isStalled)
    }

    /// Safety net for #2: if `isProcessingFrame` has been `true` for longer than a single
    /// frame's processing should ever take, the background closure that was supposed to
    /// clear it is presumed hung (not merely slow) — force-clear it here so the bubble
    /// doesn't permanently stop compositing new frames just because one frame's Vision call
    /// blocked on a starved capture session. This does NOT cancel the hung background work
    /// (Vision/`VNSequenceRequestHandler` offers no clean cancellation here) — it only stops
    /// that one stuck frame from blocking every frame after it.
    private func forceResetStuckBusyFlagIfNeeded() {
        guard isProcessingFrame, let processingStartedAt else { return }
        let elapsed = Date().timeIntervalSince(processingStartedAt)
        guard elapsed > Self.busyFlagStuckThreshold else { return }
        FileLog.log(String(format: "CameraPreviewWindowController: isProcessingFrame stuck for %.1fs — force-resetting", elapsed))
        isProcessingFrame = false
        self.processingStartedAt = nil
    }

    /// Applies (or clears) the visible "picture is stale" indication: dims the circle to
    /// 60% opacity and shows a small warning badge — per the coordinator's spec, the user
    /// must be able to SEE the picture is stale rather than trust a frozen frame.
    private func setStallIndicatorVisible(_ visible: Bool) {
        guard visible != isStallIndicatorShowing else { return }
        isStallIndicatorShowing = visible
        if visible { ensureStallBadgeView() }
        circleContainerView?.alphaValue = visible ? 0.6 : 1.0
        stallBadgeView?.isHidden = !visible
    }

    /// Builds the warning badge lazily, as a further permanent sibling in
    /// `contentContainerView` (never a subview of the circle — same "must survive
    /// `rebuildContentLayer()`" reasoning as the controls pill, Defect A), positioned over
    /// the circle's top-right corner using its CURRENT laid-out frame.
    private func ensureStallBadgeView() {
        guard stallBadgeView == nil, let container = contentContainerView, let circle = circleContainerView else { return }
        let size: CGFloat = 22
        let hosting = NSHostingView(rootView: StallBadgeView())
        hosting.frame = NSRect(x: circle.frame.maxX - size - 6, y: circle.frame.maxY - size - 6,
                                width: size, height: size)
        hosting.isHidden = true
        container.addSubview(hosting)
        stallBadgeView = hosting
    }

    /// Just hides the panel — deliberately does NOT touch `CameraSessionHubLive`'s session
    /// or its video-data output in any way.
    ///
    /// This bubble no longer owns any `AVCaptureVideoPreviewLayer`/session-graph state at
    /// all (see this type's "Virtual-background compositor" doc comment for why) — hiding
    /// is purely a panel/watchdog concern. `effectLayer` is left alone; either the camera
    /// track is still recording (in which case the graph must stay untouched — see
    /// `CaptureGraphLock`) or it's tearing down on its own, naturally, with no explicit
    /// detach needed here.
    private func hide() {
        isBubbleVisible = false
        panel?.orderOut(nil)
        setPillVisible(false, animated: false)
        stopStallWatchdog()
        hideBackgroundPicker()
        hideToolsMenu()
    }

    /// Builds the panel's permanent view scaffold: a top-level, UNCLIPPED container
    /// (`HoverTrackingView`, whose hover tracking area is reinstalled — never orphaned — on
    /// every `updateTrackingAreas()` pass) holding a masked circular sub-view for the video
    /// content. The pill is added later, as a further sibling, once `viewModel` is
    /// available (`ensurePillHostingView()`) — it is NEVER a subview of the circle, so
    /// nothing that swaps the circle's content (`rebuildContentLayer()`) can ever reach it.
    /// Actual sizing/positioning (which depends on the pill's fitted width once it exists)
    /// happens in `layoutPanel()`, called after this.
    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.diameter, height: Self.diameter),
                             styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered,
                             defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.ignoresMouseEvents = false

        let container = HoverTrackingView(frame: NSRect(x: 0, y: 0, width: Self.diameter, height: Self.diameter))
        container.wantsLayer = true
        // Deliberately NOT masked/cornered here (Defect B) — this view's bounds are the
        // full circle+pill bounding box, and clipping it would cut the pill off exactly
        // like the old in-circle layout did.
        container.onHoverChange = { [weak self] hovering in
            if hovering { self?.setPillVisible(true, animated: true) }
        }
        panel.contentView = container
        contentContainerView = container

        let circle = NSView(frame: NSRect(origin: .zero, size: previewSize))
        circle.wantsLayer = true
        circle.layer?.cornerRadius = Self.diameter / 2
        circle.layer?.masksToBounds = true
        container.addSubview(circle)
        circleContainerView = circle

        return panel
    }

    /// Builds the controls pill as a permanent sibling of the circle inside
    /// `contentContainerView`, lazily — it needs `viewModel`, which may not be set yet the
    /// very first time `show(session:)` runs during app startup wiring. Once built it is
    /// never removed/rebuilt for the lifetime of the panel (Defect A) — only its `alphaValue`
    /// is toggled, by `setPillVisible(_:animated:)`.
    private func ensurePillHostingView() {
        guard pillHostingView == nil, let container = contentContainerView, let viewModel else { return }
        let pill = RecordingPillView(
            viewModel: viewModel,
            tools: viewModel.recordingTools,
            onStop: { [weak self] in self?.performStop() },
            onCancel: { [weak self] in self?.performCancelWithConfirm() },
            onRestart: { [weak self] in self?.performRestartWithConfirm() },
            onOpenTools: { [weak self] in self?.performToggleToolsMenu() },
            // `nil` on the camera-OFF standalone HUD pill (`makeHUDPanel`) — there's no
            // camera video for a background effect to apply to there.
            onOpenBackgroundPicker: { [weak self] in self?.performToggleBackgroundPicker() })
        viewModel.recordingTools.onStop = { [weak self] in self?.performStop() }
        let hosting: NSHostingView<RecordingPillView> = FirstMouseHostingView(rootView: pill)
        hosting.alphaValue = 0
        container.addSubview(hosting)
        pillHostingView = hosting
    }

    /// Sizes and positions the panel, its container, the circle, and the pill (Defect B):
    /// the panel frame becomes the bounding box of circle + pill — never smaller than the
    /// pill's own fitted width, so the pill is never clipped — with the pill centered
    /// horizontally below the circle, separated by `pillGap`. Called once, right after the
    /// pill is (or fails to be) built in `show(session:)`; re-positions at the default
    /// bottom-right spot each time, same as before this fix (dragging already reset on
    /// every `show(session:)` call prior to this change too).
    private func layoutPanel() {
        guard let panel, let container = contentContainerView, let circle = circleContainerView else { return }

        let pillWidth: CGFloat
        if let pillHostingView {
            pillHostingView.frame.size = pillHostingView.fittingSize
            pillWidth = max(pillHostingView.fittingSize.width, previewSize.width * 0.5)
        } else {
            pillWidth = 0
        }
        let hasPill = pillHostingView != nil
        let totalWidth = max(previewSize.width, pillWidth)
        let totalHeight = previewSize.height + (hasPill ? Self.pillGap + Self.pillHeight : 0)

        panel.setContentSize(NSSize(width: totalWidth, height: totalHeight))
        container.frame = NSRect(x: 0, y: 0, width: totalWidth, height: totalHeight)

        let circleOriginY = hasPill ? Self.pillHeight + Self.pillGap : 0
        circle.frame = NSRect(x: (totalWidth - previewSize.width) / 2, y: circleOriginY,
                              width: previewSize.width, height: previewSize.height)
        circle.layer?.cornerRadius = isCameraOnlyCanvas ? 18 : Self.diameter / 2
        effectLayer?.frame = CGRect(origin: .zero, size: previewSize)

        if let pillHostingView {
            let width = pillHostingView.fittingSize.width
            pillHostingView.frame = NSRect(x: (totalWidth - width) / 2, y: 0,
                                            width: width, height: Self.pillHeight)
        }

        if isCameraOnlyCanvas {
            positionCentered(panel, size: NSSize(width: totalWidth, height: totalHeight))
        } else {
            positionBottomRight(panel, size: NSSize(width: totalWidth, height: totalHeight))
        }
    }

    private func desiredPreviewSize() -> NSSize {
        guard isCameraOnlyCanvas else { return NSSize(width: Self.diameter, height: Self.diameter) }
        let base: NSSize
        switch viewModel?.cameraCanvasFormat ?? .portrait {
        case .landscape: base = NSSize(width: 640, height: 360)
        case .portrait: base = NSSize(width: 360, height: 640)
        case .square: base = NSSize(width: 520, height: 520)
        }
        guard let visible = NSScreen.main?.visibleFrame else { return base }
        let scale = min(1, visible.width * 0.72 / base.width,
                        visible.height * 0.72 / base.height)
        return NSSize(width: floor(base.width * scale), height: floor(base.height * scale))
    }

    private func positionCentered(_ panel: NSPanel, size: NSSize) {
        guard let frame = NSScreen.main?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2,
                                     y: frame.midY - size.height / 2))
    }

    /// Shows/hides the hover-triggered controls pill positioned below the camera bubble.
    /// The pill itself is a PERMANENT sibling view (built once by `ensurePillHostingView()`,
    /// never rebuilt) — this only toggles `alphaValue`, so nothing here can orphan it the
    /// way the old effect-toggle rebuild did (Defect A).
    private func setPillVisible(_ visible: Bool, animated: Bool) {
        ensurePillHostingView()
        guard let hosting = pillHostingView else { return }
        let apply = { hosting.alphaValue = visible ? 1 : 0 }
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                hosting.animator().alphaValue = visible ? 1 : 0
            }
        } else {
            apply()
        }
    }

    /// Bound to the pill's tools button: a plain toggle, anchored to whichever surface
    /// (camera bubble or camera-off HUD) is carrying the pill right now.
    private func performToggleToolsMenu() {
        if toolsMenuPanel?.isVisible == true { hideToolsMenu(); return }
        guard let viewModel, let anchor = isBubbleVisible ? panel : hudPanel else { return }
        hideBackgroundPicker()
        let menu = RecordingToolsMenuView(
            controller: viewModel.recordingTools,
            elementCount: viewModel.privateElementCount,
            onPickElements: { [weak self] in
                self?.hideToolsMenu()
                self?.viewModel?.choosePrivacyElements()
            },
            onSelect: { [weak self] tool in
                self?.hideToolsMenu()
                self?.viewModel?.recordingTools.toggle(tool)
            })
        let hosting = FirstMouseHostingView(rootView: menu)
        let size = hosting.fittingSize
        hosting.frame = NSRect(origin: .zero, size: size)
        let menuPanel = toolsMenuPanel ?? {
            let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            return panel
        }()
        menuPanel.contentView = hosting
        menuPanel.setContentSize(size)
        toolsMenuPanel = menuPanel
        // A dropdown belongs to its button: centered on the click, growing straight up from
        // the pill (over the camera circle while it is open) — not parked beside the bubble.
        let screenFrame = anchor.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? anchor.frame
        let pillTop = isBubbleVisible ? anchor.frame.minY + Self.pillHeight : anchor.frame.midY + Self.pillHeight / 2
        let pillBottom = pillTop - Self.pillHeight
        let inset = BackgroundPickerPlacement.edgeInset
        var origin = CGPoint(x: NSEvent.mouseLocation.x - size.width / 2, y: pillTop + 6)
        if origin.y + size.height > screenFrame.maxY - inset { origin.y = pillBottom - 6 - size.height }
        origin.x = min(max(origin.x, screenFrame.minX + inset), max(screenFrame.minX + inset, screenFrame.maxX - size.width - inset))
        origin.y = min(max(origin.y, screenFrame.minY + inset), max(screenFrame.minY + inset, screenFrame.maxY - size.height - inset))
        menuPanel.setFrameOrigin(origin)
        menuPanel.orderFrontRegardless()
        toolsMenuClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in self?.hideToolsMenu() }
        }
    }

    private func hideToolsMenu() {
        toolsMenuPanel?.orderOut(nil)
        if let toolsMenuClickMonitor { NSEvent.removeMonitor(toolsMenuClickMonitor) }
        toolsMenuClickMonitor = nil
    }

    private func makeHUDPanel(with viewModel: RecorderViewModel) -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.hudSize),
                             styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered,
                             defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.ignoresMouseEvents = false

        let pill = RecordingPillView(
            viewModel: viewModel,
            tools: viewModel.recordingTools,
            onStop: { [weak self] in self?.performStop() },
            onCancel: { [weak self] in self?.performCancelWithConfirm() },
            onRestart: { [weak self] in self?.performRestartWithConfirm() },
            onOpenTools: { [weak self] in self?.performToggleToolsMenu() })
        viewModel.recordingTools.onStop = { [weak self] in self?.performStop() }
        let hosting = FirstMouseHostingView(rootView: pill)
        hosting.frame = NSRect(origin: .zero, size: Self.hudSize)
        panel.contentView = hosting

        return panel
    }

    /// Same "stop, then open the finished project" flow as the menu bar's "Стоп" button —
    /// routed through `viewModel.openEditorAfterStop` (wired by `LauncherView`, which owns
    /// the `openWindow` environment action this controller has no access to).
    private func performStop() {
        guard let viewModel else { return }
        Task { @MainActor in
            if let url = await viewModel.stopRecording() {
                viewModel.openEditorAfterStop?(url)
            }
        }
    }

    private func performCancelWithConfirm() {
        let alert = NSAlert()
        alert.messageText = QreataL10n.tr("recording.deleteQuestion")
        alert.alertStyle = .warning
        alert.addButton(withTitle: QreataL10n.tr("library.delete"))
        alert.addButton(withTitle: QreataL10n.tr("recording.keep"))
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let viewModel else { return }
        Task { @MainActor in
            await viewModel.cancelRecording()
        }
    }

    /// Same confirm dialog `LauncherRecordingView.performRestart` used to show before the
    /// launcher panel stopped rendering recording-state UI (see `AppDelegate`'s
    /// auto-hide-on-recording behavior) — restarting mid-take is just as destructive as
    /// cancelling, so it gets the same guard against an accidental click.
    private func performRestartWithConfirm() {
        let alert = NSAlert()
        alert.messageText = QreataL10n.tr("recording.restartQuestion")
        alert.informativeText = QreataL10n.tr("recording.restartMessage")
        alert.alertStyle = .warning
        alert.addButton(withTitle: QreataL10n.tr("recording.restart"))
        alert.addButton(withTitle: QreataL10n.tr("settings.cancel"))
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let viewModel else { return }
        Task { @MainActor in
            await viewModel.restartRecording()
        }
    }

    /// Default placement: bottom-right of the main screen, inset by `margin`. The user can
    /// drag it anywhere afterward via `isMovableByWindowBackground`.
    private func positionBottomRight(_ panel: NSPanel, size: NSSize) {
        guard let screenFrame = NSScreen.main?.visibleFrame else { return }
        let origin = NSPoint(x: screenFrame.maxX - size.width - Self.margin,
                              y: screenFrame.minY + Self.margin)
        panel.setFrameOrigin(origin)
    }
}

/// The recording surfaces float over other apps while Qreata is inactive: the first click
/// on them must press the button, not just bring the window forward.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Content view for the camera bubble panel — hosts the video preview layer and reports
/// mouse hover in/out so the controller can fade the controls pill overlay in and out.
private final class HoverTrackingView: NSView {
    var onHoverChange: ((Bool) -> Void)?
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(rect: bounds,
                                   options: [.mouseEnteredAndExited, .activeAlways],
                                   owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChange?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChange?(false)
    }
}

/// Small warning badge shown over the bubble's top-right corner while
/// `CameraPreviewWindowController`'s stall watchdog considers the current frame stale — the
/// visible half of "degrade visibly instead of silently freezing".
private struct StallBadgeView: View {
    var body: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(Color(hex: "#F5A623"))
            .frame(width: 22, height: 22)
            .background(Circle().fill(Color(hex: "#191919").opacity(0.88)))
    }
}

/// Compact dark capsule with the recording timer + pause/stop/cancel controls, shared by
/// the camera bubble's hover overlay and the camera-off standalone HUD pill.
private struct RecordingPillView: View {
    @ObservedObject var viewModel: RecorderViewModel
    @ObservedObject var tools: RecordingToolsController
    let onStop: () -> Void
    let onCancel: () -> Void
    /// Discards the current take and starts a fresh one — the same capability
    /// `LauncherRecordingView`'s "Перезапуск" control used to provide before the launcher
    /// panel stopped rendering recording-state UI at all (see `AppDelegate`'s
    /// auto-hide-on-recording behavior).
    let onRestart: () -> Void
    /// Opens the tools dropdown (blur, drawing) — see `RecordingToolsMenuView`.
    var onOpenTools: (() -> Void)? = nil
    /// Opens (or closes) the anchored background-picker panel — see
    /// `CameraPreviewWindowController`'s "Background picker" section. `nil` hides the
    /// control entirely — the camera-OFF standalone HUD pill (`CameraPreviewWindowController
    /// .makeHUDPanel`) has no camera video for an effect to apply to.
    var onOpenBackgroundPicker: (() -> Void)?

    @State private var elapsed: Double = 0
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    /// Defect B: this used to be drawn INSIDE the circular bubble, so its ~6 tiny glyphs
    /// got cut off by the circle's mask ("настройки в нём обрезаются внутри"). The
    /// controller now sizes and positions this pill as its own view BELOW the circle
    /// (`CameraPreviewWindowController.layoutPanel()`), so here it only needs to lay itself
    /// out to its natural content size — nothing clips it anymore.
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                Text(formattedElapsed)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .monospacedDigit()

                Rectangle()
                    .fill(Color(hex: "#94A3B8").opacity(0.20))
                    .frame(width: 1, height: 18)

                Button(action: togglePause) {
                    iconTapTarget(systemName: viewModel.isPaused ? "play.fill" : "pause.fill")
                }
                .buttonStyle(.plain)
                .help(viewModel.isPaused ? QreataL10n.tr("editor.resume") : QreataL10n.tr("editor.pause"))

                if viewModel.recordingMode == .screen, let onOpenTools {
                    // Fixed width: the pill is laid out once by AppKit, so nothing in here
                    // may change its fitted size later. Active marks show as a dot instead
                    // of a growing counter.
                    Button(action: onOpenTools) {
                        HStack(spacing: 4) {
                            Image(systemName: tools.activeTool?.symbol ?? "pencil.tip.crop.circle")
                                .font(.system(size: 14, weight: .semibold))
                                .frame(width: 18)
                            Image(systemName: "chevron.up").font(.system(size: 8, weight: .bold)).opacity(0.7)
                        }
                        .frame(width: 44, height: 26)
                        .background(tools.activeTool == nil ? Color.white.opacity(0.12) : Color(hex: "#F43F5E"))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .overlay(alignment: .topTrailing) {
                            if tools.activeTool == nil, tools.itemCount + viewModel.privateElementCount > 0 {
                                Circle().fill(Color(hex: "#F43F5E")).frame(width: 7, height: 7).offset(x: 2, y: -2)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(QreataL10n.tr("tools.button"))
                    .accessibilityLabel(QreataL10n.tr("tools.button"))
                }

                StopButton(action: onStop)
                    .help(QreataL10n.tr("recording.stop"))

                Button(action: onRestart) {
                    iconTapTarget(systemName: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.plain)
                .help(QreataL10n.tr("recording.restart"))

                Button(action: onCancel) {
                    iconTapTarget(systemName: "trash")
                }
                .buttonStyle(.plain)
                .help(QreataL10n.tr("settings.cancel"))

                if let onOpenBackgroundPicker {
                    Button(action: onOpenBackgroundPicker) {
                        iconTapTarget(systemName: "person.and.background.dotted")
                    }
                    .buttonStyle(.plain)
                    .help(QreataL10n.format("recording.cameraBackground", backgroundLabelText))
                }

                // Always reserve this slot. A warning must never change the hosting
                // view's fitted width after the AppKit panel has been laid out and shove
                // the timer beyond its bounds. The full message lives in the tooltip.
                Group {
                    if let warning = viewModel.activeCaptureHealthMessage {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color(hex: "#FBBF24"))
                            .help(warning)
                            .accessibilityLabel(warning)
                    } else {
                        Color.clear
                            .accessibilityHidden(true)
                    }
                }
                .frame(width: 28, height: 28)
            }
        }
        // Flat dark pill per the app's design canon (apps/web/app/globals.css): no
        // gradients/glows anywhere — #191919 at 88% opacity, radius 999 (a `Capsule` IS
        // that radius), 1px hairline border at white 10%.
        .foregroundStyle(Color.white.opacity(0.92))
        .padding(.horizontal, 10)
        .frame(minHeight: 40)
        .fixedSize()
        .background(
            Capsule()
                .fill(Color(hex: "#191919").opacity(0.88))
                .overlay(Capsule().stroke(Color.white.opacity(0.10), lineWidth: 1))
        )
        .onReceive(timer) { _ in elapsed = viewModel.currentElapsed() }
        .onAppear { elapsed = viewModel.currentElapsed() }
    }

    /// Icons render at 15pt, but every button's actual hit target is padded out to at
    /// least 28x28pt — the icon glyph alone is too small a click target for a floating
    /// panel like this.
    private func iconTapTarget(systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 15))
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
    }

    /// Flat accent-red circular Stop control — deliberately no gradient/shadow, per the
    /// app's design canon (apps/web/app/globals.css): `#F43F5E` flat fill, darkening to
    /// `#BE123C` on hover, both flat, with a plain white square glyph.
    private struct StopButton: View {
        let action: () -> Void
        @State private var isHovering = false

        var body: some View {
            Button(action: action) {
                ZStack {
                    Circle()
                        .fill(isHovering ? Color(hex: "#BE123C") : Color(hex: "#F43F5E"))
                        .frame(width: 28, height: 28)
                    Rectangle()
                        .fill(Color.white)
                        .frame(width: 10, height: 10)
                }
            }
            .buttonStyle(.plain)
            .onHover { isHovering = $0 }
        }
    }

    private var formattedElapsed: String {
        let total = max(0, Int(elapsed))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private var backgroundLabelText: String {
        switch viewModel.cameraBackground {
        case .none: QreataL10n.tr("effects.none")
        case .blur: QreataL10n.tr("effects.blur")
        case .color: QreataL10n.tr("effects.color")
        }
    }

    private func togglePause() {
        Task {
            if viewModel.isPaused {
                await viewModel.resumeRecording()
            } else {
                await viewModel.pauseRecording()
            }
        }
    }

}

/// The bubble's background picker — flat light card per Theme.Launcher's web canon (`#F7F3EE`
/// background, white option rows, `#191919` text, `#F43F5E` accent, 16pt radius, no
/// gradients/glows anywhere). Shown in its own anchored `NSPanel`
/// (`CameraPreviewWindowController.showBackgroundPicker()`) rather than inside the bubble's
/// own circular/pill panel, so nothing here is ever clipped — the whole point of this
/// picker existing (see that section's doc comment for the "обрезается" root cause).
///
/// Every row is a real, individually-hit-testable SwiftUI `Button` — real color swatches
/// (filled `Circle`s, not a monochrome `NSMenu` glyph — see `LauncherIdleView.colorSwatchRow`'s
/// doc comment for why an `NSMenu` item specifically can't tint icons), an obvious hover
/// highlight on every option, and a checkmark on whichever one is currently active.
private struct BackgroundPickerView: View {
    let current: CameraBackgroundEffect?
    let onSelect: (CameraBackgroundEffect?) -> Void

    /// Same five presets `LauncherIdleView.cameraBackgroundColorPresets` offers on the
    /// pre-recording setup screen — one shared palette across both pickers.
    private static let colorPresets = ["#191919", "#0F172A", "#F43F5E", "#FFFFFF", "#1E293B"]
    /// Fixed default intensity, matching the bubble's old cycle-button default.
    private static let defaultBlurIntensity = 0.7

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(QreataL10n.tr("launcher.cameraBackground"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.Launcher.textMuted)

            VStack(spacing: 6) {
                PickerOptionRow(title: QreataL10n.tr("effects.noBackground"), isSelected: current == nil) {
                    onSelect(nil)
                }
                PickerOptionRow(title: QreataL10n.tr("effects.blur"), isSelected: isBlur) {
                    onSelect(.blur(intensity: Self.defaultBlurIntensity))
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(QreataL10n.tr("effects.color"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.Launcher.textMuted)
                HStack(spacing: 10) {
                    ForEach(Self.colorPresets, id: \.self) { hex in
                        colorSwatch(hex: hex)
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 224, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.Launcher.background)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.Launcher.line, lineWidth: 1)
        )
    }

    private var isBlur: Bool {
        if case .blur = current { return true }
        return false
    }

    private func colorSwatch(hex: String) -> some View {
        let isSelected: Bool = {
            if case .color(let currentHex) = current { return currentHex.caseInsensitiveCompare(hex) == .orderedSame }
            return false
        }()
        return Button {
            onSelect(.color(hex: hex))
        } label: {
            Circle()
                .fill(Color(hex: hex))
                .frame(width: 28, height: 28)
                .overlay(
                    Circle().stroke(isSelected ? Theme.Launcher.accent : Theme.Launcher.line,
                                    lineWidth: isSelected ? 2 : 1)
                )
        }
        .buttonStyle(.plain)
        .help(hex)
    }
}

/// One clickable row inside `BackgroundPickerView` — full-width hit target (not just the
/// text glyphs), an obvious hover background, and a checkmark when it's the active option.
private struct PickerOptionRow: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.Launcher.textPrimary)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.Launcher.accent)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isHovering ? Theme.Launcher.accentSoft : Theme.Launcher.surface)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

/// Opts a bundle of non-`Sendable` values into crossing a `@Sendable` closure boundary
/// explicitly, for the narrow case (a background-queue compositing hop) where the
/// caller's own guards already establish nothing else touches them concurrently. Mirrors
/// `Recorder`'s own `UncheckedSendableBox` (internal to that module, so not reusable here).
/// Internal (not `private`) — also used by `PreviewPlayerView.EditorCameraBubbleCompositor`,
/// the editor's real-effect-rendering counterpart to this file's live bubble compositor.
struct UncheckedSendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// Owns the two `CVPixelBufferPool`s behind the live bubble's downscale-before-composite
/// perf fix (see `CameraPreviewWindowController`'s "Perf: composite at display resolution"
/// doc comment): one for the downscaled INPUT frame (fed to segmentation + compositing),
/// one for the composited OUTPUT frame (displayed via its IOSurface, no `CGImage`). A
/// plain class — NOT `@MainActor` — mirroring `PersonSegmentationLive`'s own pool: both
/// are only ever driven from `CameraPreviewWindowController.frameProcessingQueue`, one
/// serial queue, so mutating pool state without actor isolation is safe by construction,
/// not by accident.
final class BubbleFrameRenderer {
    private var downscalePool: CVPixelBufferPool?
    private var downscalePoolSize: (width: Int, height: Int) = (0, 0)
    private var displayPool: CVPixelBufferPool?
    private var displayPoolSize: (width: Int, height: Int) = (0, 0)

    /// Renders a downscaled copy of `pixelBuffer` sized so its SMALLER dimension matches
    /// `targetSize` (the bubble's own pixel size) — the larger dimension keeps the
    /// source's aspect ratio, since `effectLayer`'s `contentsGravity = .resizeAspectFill`
    /// crops the rest at display time, exactly like it already did for the untouched
    /// full-resolution frame. Never upscales a camera frame smaller than the bubble.
    func downscale(_ pixelBuffer: CVPixelBuffer, targetSize: CGFloat, context: CIContext) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        guard width > 0, height > 0, targetSize > 0 else { return nil }
        let scale = min(1, targetSize / CGFloat(min(width, height)))
        guard scale < 1 else { return pixelBuffer } // already at/under target — nothing to do
        let targetWidth = max(1, Int((CGFloat(width) * scale).rounded()))
        let targetHeight = max(1, Int((CGFloat(height) * scale).rounded()))

        guard let pool = pool(&downscalePool, size: &downscalePoolSize, width: targetWidth, height: targetHeight) else {
            return nil
        }
        var out: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) == kCVReturnSuccess, let out else { return nil }
        let scaled = CIImage(cvPixelBuffer: pixelBuffer).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        context.render(scaled, to: out)
        return out
    }

    /// Renders `image` into a reused, IOSurface-backed `CVPixelBuffer` sized to its own
    /// extent — the caller assigns that buffer's IOSurface straight to a `CALayer`'s
    /// `contents`, with no `CGImage`/CPU pixel copy anywhere in the path.
    func renderForDisplay(_ image: CIImage, context: CIContext) -> CVPixelBuffer? {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return nil }
        let width = max(1, Int(extent.width.rounded()))
        let height = max(1, Int(extent.height.rounded()))
        guard let pool = pool(&displayPool, size: &displayPoolSize, width: width, height: height) else { return nil }
        var out: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) == kCVReturnSuccess, let out else { return nil }
        context.render(image, to: out)
        return out
    }

    /// Lazily creates (and re-creates on size change) an IOSurface-backed pool — shared
    /// shape between `downscalePool`/`displayPool`, parameterized by `inout` so each call
    /// site's own pool/size pair gets updated in place.
    private func pool(_ pool: inout CVPixelBufferPool?, size: inout (width: Int, height: Int),
                       width: Int, height: Int) -> CVPixelBufferPool? {
        if let pool, size.width == width, size.height == height {
            return pool
        }
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        var newPool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &newPool)
        pool = newPool
        size = (width, height)
        return newPool
    }
}
