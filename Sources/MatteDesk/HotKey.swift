import Carbon.HIToolbox

/// Option+Shift+M, system-wide. Carbon hot keys need no Accessibility permission.
@MainActor
final class HotKey {
    private var ref: EventHotKeyRef?
    private let action: @MainActor () -> Void

    init(action: @escaping @MainActor () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let hotKey = Unmanaged<HotKey>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { hotKey.action() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)

        let id = EventHotKeyID(signature: 0x4D415454 /* MATT */, id: 1)
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_M), UInt32(optionKey | shiftKey), id, GetApplicationEventTarget(), 0, &ref)
        if status == noErr { log.notice("hot key registered") } else { log.error("hot key failed: \(status)") }
    }
}
