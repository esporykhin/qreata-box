import Carbon.HIToolbox
import Recorder

/// System-wide shortcuts that exist only while a recording runs. Carbon hot keys need no
/// Accessibility permission (unlike an event tap) and work whatever window is in front, so
/// stopping or leaving drawing never depends on hovering the camera bubble.
@MainActor
final class RecordingToolsHotKey {
    struct Binding {
        let keyCode: Int
        let modifiers: Int
        let action: () -> Void
    }

    static let drawName = "⌃⌥D"
    static let stopName = "⌃⌥S"

    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var actions: [UInt32: () -> Void] = [:]
    private var handler: EventHandlerRef?
    private var nextID: UInt32 = 1

    /// Returns an id for `unregister(_:)`.
    @discardableResult
    func register(_ binding: Binding) -> UInt32 {
        installHandlerIfNeeded()
        let id = nextID; nextID += 1
        var ref: EventHotKeyRef?
        // 'QrDr'
        let status = RegisterEventHotKey(UInt32(binding.keyCode), UInt32(binding.modifiers),
                                         EventHotKeyID(signature: 0x5172_4472, id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref { refs[id] = ref; actions[id] = binding.action }
        else { FileLog.log("RecordingToolsHotKey: register keyCode=\(binding.keyCode) failed status=\(status)") }
        return id
    }

    func unregister(_ id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
        actions[id] = nil
    }

    func unregisterAll() {
        refs.values.forEach { UnregisterEventHotKey($0) }
        refs = [:]; actions = [:]
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return noErr }
            var hotKeyID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            let owner = Unmanaged<RecordingToolsHotKey>.fromOpaque(context).takeUnretainedValue()
            // Carbon delivers application events on the main thread.
            MainActor.assumeIsolated { owner.actions[hotKeyID.id]?() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
}
