import AppKit
import AVFoundation
import Recorder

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

    /// Hiding the panel isn't enough to fully let go of the capture session: an
    /// `AVCaptureVideoPreviewLayer(session:)` also holds a live connection into that
    /// session's graph, independent of its layer hierarchy membership. To neutralize a
    /// hypothesis raised by a stop-hang repro (the preview layer sharing
    /// `CameraTrackRecorderLive`'s `AVCaptureSession` might keep that session's graph busy
    /// and make `AVCaptureMovieFileOutput.stopRecording()`'s delegate callback behave
    /// differently), explicitly detach the layer from the session (`layer.session = nil`)
    /// *before* removing it from its superlayer — and, critically, before
    /// `RecorderViewModel.stopRecording()` goes on to await the session's own `stop()`
    /// (this call already happens first there; see that call site's comment).
    private func hide() {
        panel?.orderOut(nil)
        if let previewLayer {
            FileLog.log("CameraPreviewWindowController.hide: detaching preview layer from capture session")
            previewLayer.session = nil
            previewLayer.removeFromSuperlayer()
        }
        previewLayer = nil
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
