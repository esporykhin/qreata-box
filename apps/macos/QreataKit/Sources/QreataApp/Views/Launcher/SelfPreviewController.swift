import AVFoundation
import AppKit
import Recorder
import SwiftUI

/// Lightweight, recording-INDEPENDENT camera preview for the idle launcher panel's
/// self-view — its own `AVCaptureSession` + `AVCaptureDeviceInput`, entirely separate
/// from `CameraTrackRecorderLive`'s session (the one a real recording uses). `start(
/// deviceID:)`/`stop()` are idempotent no-ops when already in the requested state, so
/// `LauncherView` can call them freely on every appear/disappear/phase/device change
/// without tracking whether it's "already running" itself.
///
/// Deliberately never active while a recording is in progress — `LauncherView` only
/// calls `start(deviceID:)` while `RecorderViewModel.phase == .idle`, so this session
/// never competes with the recording camera's own session for the device. Torn down
/// (`stop()`) whenever the launcher panel isn't showing the idle state at all, so the
/// camera indicator light doesn't stay lit for a popover the user has closed.
///
/// `Live`-ish: thin AVFoundation IO wrapper, excluded from the coverage gate (same
/// rationale as `CameraTrackRecorderLive`/`CameraPreviewWindowController`).
@MainActor
final class SelfPreviewController: ObservableObject {
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "launcher.selfpreview.session")
    private var currentInput: AVCaptureDeviceInput?
    private var currentDeviceID: String?
    @Published private(set) var isRunning = false

    /// Non-nil (and running) only once `start(deviceID:)` has actually resolved a
    /// device — `SelfPreviewLayerView` wraps this in an `AVCaptureVideoPreviewLayer`.
    var captureSession: AVCaptureSession? { isRunning ? session : nil }

    /// Starts (or, if already running against a different device, restarts) the preview
    /// session against `deviceID` (`nil` = system default camera). A no-op if already
    /// running against the SAME device — cheap to call on every SwiftUI `onChange`.
    func start(deviceID: String?) {
        if isRunning, currentDeviceID == deviceID { return }
        // Fire-and-forget teardown of whatever was running before — NOT awaited (`start`
        // itself stays synchronous, matching every call site's expectations), but still
        // correctly ordered ahead of the new session config below: both are enqueued onto
        // the same serial `sessionQueue`, which runs them in enqueue order regardless of
        // whether this teardown's own completion has been observed yet. The AWAITABLE
        // teardown callers actually need to block on (`preRecordingHandoff`, before a real
        // recording claims the camera) goes through the public `stop()` below instead.
        teardown(resume: nil)
        guard let device = resolveDevice(deviceID) else {
            FileLog.log("SelfPreviewController.start: no camera device resolved for id=\(deviceID ?? "default")")
            return
        }
        do {
            let input = try AVCaptureDeviceInput(device: device)
            currentInput = input
            currentDeviceID = deviceID
            isRunning = true
            // `AVCaptureSession`/`AVCaptureDeviceInput` aren't `Sendable` — bundled into
            // one `@unchecked Sendable` box (mirrors `CameraPreviewWindow.swift`'s own
            // use of the same type) so `sessionQueue.async`'s closure can capture them
            // without a pile of individual opt-outs; nothing else touches `session`/
            // `input` concurrently while this is in flight.
            let box = UncheckedSendableBox((session: session, input: input))
            sessionQueue.async {
                let (session, input) = box.value
                session.beginConfiguration()
                session.sessionPreset = .medium
                if session.canAddInput(input) {
                    session.addInput(input)
                }
                session.commitConfiguration()
                session.startRunning()
            }
        } catch {
            FileLog.log("SelfPreviewController.start: failed to open device: \(error.localizedDescription)")
        }
    }

    /// Stops the preview session and only returns once the teardown (`stopRunning` +
    /// `removeInput`, on `sessionQueue`) has actually finished — critical for
    /// `RecorderViewModel.preRecordingHandoff`, which needs the camera device fully
    /// released before a real recording tries to open it (see that property's doc
    /// comment). A second `stop()` call while the first is still in flight resolves
    /// immediately without waiting: `isRunning` flips to `false` synchronously, before
    /// the async teardown work is even enqueued, so the guard below catches it — no
    /// double-teardown, no deadlock.
    func stop() async {
        guard isRunning else { return }
        await withCheckedContinuation { continuation in
            teardown { continuation.resume() }
        }
    }

    /// Shared by `start()` (fire-and-forget, ordering-only via the serial queue) and
    /// `stop()` (awaited via `resume`). A no-op (immediately invoking `resume`, if given)
    /// when not currently running.
    private func teardown(resume: (@Sendable () -> Void)?) {
        guard isRunning else {
            resume?()
            return
        }
        isRunning = false
        let input = currentInput
        currentInput = nil
        currentDeviceID = nil
        let box = UncheckedSendableBox((session: session, input: input))
        sessionQueue.async {
            let (session, input) = box.value
            session.stopRunning()
            if let input {
                session.beginConfiguration()
                session.removeInput(input)
                session.commitConfiguration()
            }
            resume?()
        }
    }

    private func resolveDevice(_ deviceID: String?) -> AVCaptureDevice? {
        guard let deviceID else { return AVCaptureDevice.default(for: .video) }
        return AVCaptureDevice(uniqueID: deviceID) ?? AVCaptureDevice.default(for: .video)
    }
}

/// Hosts an `AVCaptureVideoPreviewLayer` bound to `session` as the view's own layer, via
/// `NSViewRepresentable` — the launcher-panel counterpart to `CameraPreviewWindowController`'s
/// own preview layer, `PreviewPlayerView.PlayerLayerView`'s `AVPlayerLayer` sibling.
struct SelfPreviewLayerView: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        view.layer = layer
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let layer = nsView.layer as? AVCaptureVideoPreviewLayer else { return }
        if layer.session !== session {
            layer.session = session
        }
    }
}
