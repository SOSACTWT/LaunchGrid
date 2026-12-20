import Carbon.HIToolbox
import ShortcutSupport

enum LaunchShortcut: UInt32 {
    case standard = 1, commandReturn

    var keyCode: UInt32 { UInt32(self == .standard ? kVK_Space : kVK_Return) }
    var modifiers: UInt32 { UInt32(self == .standard ? controlKey | optionKey : cmdKey) }
    var label: String { self == .standard ? "⌃⌥空格" : "⌘↩" }
}

/// Registers a single shortcut with the window server, without a global keyboard monitor.
final class HotKey {
    private var handler: EventHandlerRef?
    private var installStatus: OSStatus = noErr
    private var key: EventHotKeyRef?
    private let action: () -> Void
    private var current: LaunchShortcut?

    init(action: @escaping () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, pointer in
            guard let pointer, let event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let owner = Unmanaged<HotKey>.fromOpaque(pointer).takeUnretainedValue()
            guard result == noErr, id.signature == 0x4C477264,
                  id.id == owner.current?.rawValue else { return OSStatus(eventNotHandledErr) }
            owner.action()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        installStatus = status
        if status != noErr { handler = nil }
    }

    // A disabled exclusive hot key can still occupy its registration slot.
    // Carbon allows a non-exclusive subscriber to receive events while that
    // entry is disabled. Never relax registration for unrelated shortcuts.
    static func register(_ shortcut: LaunchShortcut, live: () -> NativeAppShortcut.Binding,
                         attempt: (UInt32) -> OSStatus) -> OSStatus {
        let result = attempt(UInt32(kEventHotKeyExclusive))
        guard result == eventHotKeyExistsErr, shortcut == .commandReturn,
              live() == .commandReturn(false) else { return result }
        return attempt(UInt32(kEventHotKeyNoOptions))
    }

    // Reserve the new combination before releasing the working shortcut.
    func bind(_ shortcut: LaunchShortcut) throws {
        guard handler != nil else { throw ShortcutError.carbon("安装快捷键处理程序", installStatus) }
        if current == shortcut { return }
        var next: EventHotKeyRef?
        let id = EventHotKeyID(signature: 0x4C477264, id: shortcut.rawValue)
        let status = Self.register(shortcut, live: NativeAppShortcut.system.live) { options in
            RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, id, GetApplicationEventTarget(),
                                options, &next)
        }
        if status == eventHotKeyExistsErr { throw ShortcutError.occupied(shortcut) }
        guard status == noErr, let next else { throw ShortcutError.carbon("注册 " + shortcut.label, status) }
        if let key {
            let result = UnregisterEventHotKey(key)
            guard result == noErr else {
                UnregisterEventHotKey(next)
                throw ShortcutError.carbon("释放原快捷键", result)
            }
        }
        key = next
        current = shortcut
    }

    func unbind() {
        if let key { UnregisterEventHotKey(key) }
        key = nil
        current = nil
    }

    deinit {
        unbind()
        if let handler { RemoveEventHandler(handler) }
    }
}
