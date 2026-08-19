/// Fan-out for a single-producer/multiple-consumer stream of values. Used to let the
/// floating camera bubble (`CameraPreviewWindowController.updateFrame`) consume the
/// `CameraTrackRecorderLive.previewFrameHandler` stream (wired through
/// `RecorderViewModel.cameraFrameSink`) without owning the pipe itself — a second
/// subscriber (the launcher panel's own recording-state preview) used to tee off the same
/// stream too, but the main window now hides itself for the whole duration of a
/// recording (see `AppDelegate`'s `phaseCancellable`), so there is nothing left in-process to feed.
///
/// Subscribers are keyed by `AnyHashable` so a caller can unsubscribe with the same key
/// it subscribed with (a `UUID`, a fixed string like `"bubble"`, whatever's convenient for
/// that caller) — a plain `[AnyHashable: (Value) -> Void]` dictionary would do the same
/// job; this exists so "subscribe"/"unsubscribe"/"broadcast" have one small, named,
/// independently-tested home instead of being hand-rolled at each call site.
///
/// `@MainActor`: every current caller (`CameraPreviewWindowController.updateFrame`,
/// the launcher's frame sink) is itself `@MainActor`-isolated, and `QreataApp` already
/// hops to the main actor before calling into `RecorderViewModel.cameraFrameSink` — see
/// that property's doc comment.
@MainActor
public final class Multicast<Value> {
    private var subscribers: [AnyHashable: (Value) -> Void] = [:]

    public init() {}

    /// Registers (or replaces, if `key` was already subscribed) a handler for future
    /// `broadcast(_:)` calls.
    public func subscribe(_ key: AnyHashable, _ handler: @escaping (Value) -> Void) {
        subscribers[key] = handler
    }

    /// No-op if `key` was never subscribed.
    public func unsubscribe(_ key: AnyHashable) {
        subscribers.removeValue(forKey: key)
    }

    public var subscriberCount: Int { subscribers.count }

    /// Calls every currently-subscribed handler with `value`, in no particular order.
    public func broadcast(_ value: Value) {
        for handler in subscribers.values {
            handler(value)
        }
    }
}
