import Carbon
import Foundation

/// Register only these shortcuts, without listening to general keyboard events.
@MainActor final class ShadeShortcuts {
    private var keys: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private weak var shade: DisplayShade?

    func register(_ shade: DisplayShade) -> Bool {
        stop()
        self.shade = shade
        let target = GetApplicationEventTarget()
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(
            target,
            { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var key = EventHotKeyID()
                guard
                    GetEventParameter(
                        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                        MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr, key.signature == 0x5242_5348
                else { return OSStatus(eventNotHandledErr) }
                let target = Unmanaged<ShadeShortcuts>.fromOpaque(context).takeUnretainedValue()
                let action = key.id
                MainActor.assumeIsolated { target.perform(action) }
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return false }
        for (index, code) in [kVK_ANSI_S, kVK_UpArrow, kVK_DownArrow].enumerated() {
            var key: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x5242_5348, id: UInt32(index))
            guard
                RegisterEventHotKey(UInt32(code), UInt32(controlKey | optionKey | cmdKey), id, target, 0, &key)
                    == noErr, let key
            else {
                stop()
                return false
            }
            keys.append(key)
        }
        return true
    }

    private func perform(_ action: UInt32) {
        guard let shade else { return }
        if action == 0 {
            shade.enable(!shade.enabled)
        } else {
            shade.adjust((shade.enabled ? shade.brightness : 1) + (action == 1 ? 0.05 : -0.05))
        }
    }

    func stop() {
        for key in keys { UnregisterEventHotKey(key) }
        keys.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }
}
