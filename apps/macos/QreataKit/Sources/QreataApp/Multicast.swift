/// Fan-out for a single-producer/multiple-consumer stream of values. Used to let both the
/// floating camera bubble (`CameraPreviewWindowController`) and the launcher popover's
/// recording-state preview (`LauncherRecordingView`, during a recording, tee-ing the same
/// live frames the bubble shows) consume the SAME `CameraTrackRecorderLive
/// .previewFrameHandler` stream (wired through `RecorderViewModel.cameraFrameSink`)
/// without either one owning the pipe or the other having to reach into its internals.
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
