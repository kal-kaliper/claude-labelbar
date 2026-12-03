import AppKit
import Carbon.HIToolbox

/// One global hotkey via Carbon `RegisterEventHotKey`. It needs no
/// Accessibility permission and no network; the event arrives on the main
/// thread's application event target.
final class HotKey {
    private static var handlers: [UInt32: () -> Void] = [:]
    private static var nextId: UInt32 = 1
    private static var handlerInstalled = false

    private var ref: EventHotKeyRef?

    /// `modifiers` are Carbon flags (`controlKey | optionKey`).
    init?(keyCode: Int, modifiers: Int, action: @escaping () -> Void) {
        if !Self.handlerInstalled {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                     eventKind: UInt32(kEventHotKeyPressed))
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
                var id = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                  EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &id)
                HotKey.handlers[id.id]?()
                return noErr
            }, 1, &spec, nil, nil)
            guard status == noErr else { return nil }
            Self.handlerInstalled = true
        }
        let id = Self.nextId
        Self.nextId += 1
        let hotKeyID = EventHotKeyID(signature: OSType(0x4C42_4152), id: id) // 'LBAR'
        guard RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), hotKeyID,
                                  GetApplicationEventTarget(), 0, &ref) == noErr else { return nil }
        Self.handlers[id] = action
        self.id = id
    }

    private var id: UInt32 = 0

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        Self.handlers[id] = nil
    }
}
