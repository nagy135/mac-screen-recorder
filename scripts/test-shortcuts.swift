// Check Carbon registration and panel-local keyboard handling without recording the desktop.
import AppKit
import Carbon

@main
struct ShortcutRoutingCheck {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            checkRegistration()
            await checkPanel(key: kVK_UpArrow, expected: .finder)
            await checkPanel(key: kVK_DownArrow, expected: .editor)
            await checkPanel(key: kVK_Escape, expected: nil)
            print("Stop shortcut, conflict fallback, cleanup, panel focus, arrows and Escape passed.")
            app.terminate(nil)
        }
        app.run()
    }

    @MainActor
    private static func checkRegistration() {
        var stops = 0
        guard let shortcut = GlobalShortcut(stop: { stops += 1 }) else {
            fatalError("Free ⌘⌥⇧D before running this check")
        }

        func send(identifier: EventHotKeyID) -> OSStatus {
            var event: EventRef?
            let created = CreateEvent(
                nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed),
                GetCurrentEventTime(), EventAttributes(kEventAttributeUserEvent), &event
            )
            guard created == noErr, let event else { return created }
            defer { ReleaseEvent(event) }
            var identifier = identifier
            let parameter = SetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                MemoryLayout<EventHotKeyID>.size, &identifier
            )
            guard parameter == noErr else { return parameter }
            return SendEventToEventTarget(event, GetApplicationEventTarget())
        }

        let identifier = EventHotKeyID(signature: 0x4D535243, id: 1)
        precondition(send(identifier: identifier) == noErr)
        _ = send(identifier: EventHotKeyID(signature: 0x4D535243, id: 2))
        _ = send(identifier: EventHotKeyID(signature: 0x42414421, id: 1))
        precondition(stops == 1, "Only the stop event should be handled")
        shortcut.unregister()
        _ = send(identifier: identifier)
        precondition(stops == 1)

        // Reserve the exact combination to reproduce a conflict from another app.
        var blocker: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(kVK_ANSI_D), UInt32(cmdKey | optionKey | shiftKey),
            EventHotKeyID(signature: 0x54455354, id: 42), GetApplicationEventTarget(),
            OptionBits(kEventHotKeyExclusive), &blocker
        )
        precondition(status == noErr && blocker != nil)
        let conflicted = GlobalShortcut { stops += 1 }
        precondition(conflicted == nil)
        UnregisterEventHotKey(blocker!)
        let restored = GlobalShortcut { stops += 1 }
        precondition(restored != nil && send(identifier: identifier) == noErr && stops == 2)
        restored?.unregister()
    }

    @MainActor
    private static func checkPanel(key: Int, expected: RecordingDestinationPanel.Destination?) async {
        let panel = RecordingDestinationPanel()
        let choice = Task { await panel.choose() }
        try? await Task.sleep(for: .milliseconds(150))
        precondition(panel.isVisible && panel.isKeyWindow, "Chooser must accept keys without a click")
        if key == kVK_UpArrow, let view = panel.contentView,
           let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: image)
            try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "dist/recording-destination.png"))
        }
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                     timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                     characters: "", charactersIgnoringModifiers: "",
                                     isARepeat: false, keyCode: UInt16(key))!
        NSApp.sendEvent(event)
        precondition(!panel.isVisible, "A single key must dismiss the chooser")
        let destination = await choice.value
        precondition(destination == expected)
    }
}
