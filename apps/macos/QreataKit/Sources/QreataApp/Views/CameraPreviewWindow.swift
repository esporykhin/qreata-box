import AppKit
import AVFoundation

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
/// `Live`-ish: excluded from the coverage gate as a thin AppKit/AVFoundation IO wrapper
/// with no fake seam to unit test against (same rationale as the `*Live` recorder types).
@MainActor
final class CameraPreviewWindowController {
    private static let diameter: CGFloat = 180
    private static let margin: CGFloat = 24

    private var panel: NSPanel?
    private var previewLayer: AVCaptureVideoPreviewLayer?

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

    private func show(session: AVCaptureSession) {
        let panel = self.panel ?? makePanel()
        self.panel = panel

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = CGRect(x: 0, y: 0, width: Self.diameter, height: Self.diameter)
        panel.contentView?.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        panel.contentView?.layer?.addSublayer(layer)
        previewLayer = layer

        positionBottomRight(panel)
        panel.orderFrontRegardless()
    }

    /// Just hides the panel — deliberately does NOT touch `previewLayer.session`.
    ///
    /// An earlier version eagerly cleared it here (`previewLayer.session = nil`, then
    /// removed the layer from its superlayer) to neutralize a stop-hang hypothesis: the
    /// preview layer sharing `CameraTrackRecorderLive`'s `AVCaptureSession` might keep
    /// that session's graph busy and make `AVCaptureMovieFileOutput.stopRecording()`'s
    /// delegate callback behave differently. That hypothesis is now proven not just
    /// unnecessary but actively harmful: detaching the layer from a session that's still
    /// recording is itself a capture-graph reconfiguration event, and a live repro caught
    /// it triggering exactly the kind of early `AVCaptureMovieFileOutput` finalize this
    /// whole recorder has been chasing (in that repro the finalize happened to be benign —
    /// a complete file — but the underlying mechanism is exactly the "reconfiguring an
    /// active session's graph can finalize the movie output" class of bug that motivated
    /// `CameraTrackRecorderLive.attachPreviewIfNeeded`'s reordering in the first place, so
    /// there is no reason to court it here too). The layer is simply replaced wholesale
    /// the next time `show(session:)` runs (which already clears old sublayers first) —
    /// or, if the camera track itself is being torn down, dies along with the session/app
    /// state naturally. No explicit detach needed.
    private func hide() {
        panel?.orderOut(nil)
    }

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

        let content = NSView(frame: NSRect(x: 0, y: 0, width: Self.diameter, height: Self.diameter))
        content.wantsLayer = true
        content.layer?.cornerRadius = Self.diameter / 2
        content.layer?.masksToBounds = true
        panel.contentView = content

        return panel
    }

    /// Default placement: bottom-right of the main screen, inset by `margin`. The user can
    /// drag it anywhere afterward via `isMovableByWindowBackground`.
    private func positionBottomRight(_ panel: NSPanel) {
        guard let screenFrame = NSScreen.main?.visibleFrame else { return }
        let origin = NSPoint(x: screenFrame.maxX - Self.diameter - Self.margin,
                              y: screenFrame.minY + Self.margin)
        panel.setFrameOrigin(origin)
    }
}
