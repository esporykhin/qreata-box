import Foundation

/// Tracks whether `CameraSessionHubLive`'s shared `AVCaptureSession` graph may currently be
/// mutated, and gates every graph-mutating operation (`beginConfiguration`/`addInput`/
/// `removeInput`/`addOutput`/`removeOutput`, and — just as fatal — constructing a fresh
/// `AVCaptureVideoPreviewLayer(session:)`) through one place.
///
/// ROOT CAUSE this exists for: `CameraPreviewWindowController.rebuildContentLayer()` used to
/// construct a brand-new `AVCaptureVideoPreviewLayer(session:)` every time the bubble's
/// virtual-background effect was cycled (nil → blur → color → nil), INCLUDING mid-recording
/// — a live repro (`~/Library/Logs/Qreata/qreata.log`, ~11:12:45–11:12:57) showed
/// `performCycleBackground: nil -> blur(0.7)` immediately followed by
/// `fileOutput.didFinishRecordingTo` with `stopWasRequested=false`, finalizing a ~22s take
/// at 6.96s. Attaching (or releasing, on dealloc) a preview layer reconfigures the capture
/// graph exactly like `addOutput`/`removeOutput` does, and AVFoundation responds to an
/// in-flight graph reconfiguration by finalizing whatever `AVCaptureMovieFileOutput` is
/// currently writing — silently ending the recording.
///
/// The real fix is structural: the live bubble no longer creates an
/// `AVCaptureVideoPreviewLayer` at all — both "no effect" and an active effect now render
/// off `CameraSessionHubLive`'s single always-attached `AVCaptureVideoDataOutput` (see
/// `CameraPreviewWindowController`), so an effect toggle never touches the session. This
/// lock is the structural BACKSTOP: `CameraSessionHubLive.reconfigure`/`stop` (the only two
/// places that still touch the session's graph) check it first and refuse — loudly, via
/// `FileLog` — instead of silently running, so a future regression here shows up as a clear
/// log line instead of quietly eating footage again. Deliberately does not
/// `assertionFailure`/crash: a refused mutation must degrade to "the in-progress recording
/// keeps working, the mutation just doesn't happen" even in production.
///
/// Pure state — no AVFoundation dependency — so this (and `CameraSessionHubLive`'s use of
/// it) is unit-testable without a real camera. `@MainActor`-free by design: callers decide
/// their own isolation.
struct CaptureGraphLock {
    private(set) var isRecording = false

    /// Called once a movie-output recording has actually started
    /// (`CameraTrackRecorderLive.beginRecording`, right before `output.startRecording`).
    mutating func lockForRecording() {
        isRecording = true
    }

    /// Called once a recording has fully stopped (`CameraTrackRecorderLive.stop`) or a
    /// start attempt failed before ever recording anything
    /// (`CameraTrackRecorderLive.cleanUpAfterStartFailure`) — idempotent, safe to call even
    /// if never locked.
    mutating func unlockAfterRecording() {
        isRecording = false
    }

    /// `true` if a graph-mutating call may proceed right now. Callers must check this
    /// BEFORE calling any AVCaptureSession graph-mutating method (or constructing a preview
    /// layer) and must not perform the mutation at all when it returns `false`.
    var mayMutate: Bool { !isRecording }
}
