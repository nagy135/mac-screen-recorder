import Carbon

@MainActor
final class GlobalShortcut {
    static let label = "⌘⌥⇧D"
    private static let identifier = EventHotKeyID(signature: 0x4D535243, id: 1) // MSRC
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let stop: @MainActor () -> Void

    init?(stop: @escaping @MainActor () -> Void) {
        self.stop = stop
        let target = GetApplicationEventTarget()
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)
        )
        let status = InstallEventHandler(
            target,
            { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var identifier = EventHotKeyID()
                let result = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier
                )
                guard result == noErr else { return result }
                // Carbon dispatches application-target events on the main thread.
                return MainActor.assumeIsolated {
                    guard identifier.signature == GlobalShortcut.identifier.signature,
                          identifier.id == GlobalShortcut.identifier.id else {
                        return OSStatus(eventNotHandledErr)
                    }
                    Unmanaged<GlobalShortcut>.fromOpaque(context).takeUnretainedValue().stop()
                    return noErr
                }
            },
            1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &handler
        )
        guard status == noErr else {
            NSLog("Stop shortcut handler unavailable (error %d)", status)
            return nil
        }

        let registration = RegisterEventHotKey(
            UInt32(kVK_ANSI_D), UInt32(cmdKey | optionKey | shiftKey),
            Self.identifier, target, OptionBits(kEventHotKeyExclusive), &hotKey
        )
        guard registration == noErr, hotKey != nil else {
            NSLog("Stop shortcut %@ unavailable (error %d). Use the menu bar dot.", Self.label, registration)
            unregister()
            return nil
        }
    }

    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
    }
}
