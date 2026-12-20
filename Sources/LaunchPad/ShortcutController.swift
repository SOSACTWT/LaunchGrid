import Foundation
import ShortcutSupport

enum ShortcutError: LocalizedError {
    case carbon(String, Int32)
    case unavailable, occupied(LaunchShortcut), restoreFailed, gestureUnavailable, recoveryUnavailable

    var errorDescription: String? {
        switch self {
        case .carbon(let action, let status):
            return "无法" + action + "。系统返回错误码 " + String(status) + "。"
        case .unavailable:
            return "无法确认系统 ⌘↩ 的当前状态。请检查“系统设置 → 键盘 → 键盘快捷键 → 聚焦 → 显示 App”，然后重试。"
        case .occupied(let shortcut):
            return "无法注册 \(shortcut.label)。请检查其他应用是否正在使用这个组合键。"
        case .restoreFailed:
            return "无法确认原生操作是否已恢复。请检查系统设置中的“聚焦 → 显示 App”和“触控板 → 更多手势”。"
        case .gestureUnavailable:
            return "无法安全暂停原生四指捏合和张开。请检查触控板连接及系统的“更多手势”设置。"
        case .recoveryUnavailable:
            return "恢复进程不可用，已停止接管。请从安装包重新安装完整的 LaunchGrid。"
        }
    }
}

/// One switch owns the full lifetime of both controls. Keep the user's
/// choice separate from the resources held by this particular process.
final class ShortcutController {
    private let preference = "nativeControls"
    private let checkedRecovery = "checkedNativeShortcutRecovery"
    private let returnKeyboard = "restoreCommandReturnOnExit"
    private let defaults: UserDefaults
    private let native: NativeAppShortcut
    private let pinch: NativePinch
    private let startGestures: () -> Bool
    private let stopGestures: () -> Void
    private let recoverInterrupted: () -> Bool
    private let makeRecovery: (RecoveryPlan) -> ShortcutRecovery?
    private let bind: (LaunchShortcut) throws -> Void
    private let unbind: () -> Void
    private var plan: RecoveryPlan = []
    private var recovery: ShortcutRecovery?
    private(set) var active: LaunchShortcut?
    private(set) var gesturesActive = false
    var onFailure: ((ShortcutError) -> Void)?

    init(defaults: UserDefaults, native: NativeAppShortcut, pinch: NativePinch,
         startGestures: @escaping () -> Bool, stopGestures: @escaping () -> Void,
         recoverInterrupted: @escaping () -> Bool,
         makeRecovery: @escaping (RecoveryPlan) -> ShortcutRecovery? = ShortcutRecovery.launch,
         bind: @escaping (LaunchShortcut) throws -> Void, unbind: @escaping () -> Void) {
        self.defaults = defaults
        self.native = native
        self.pinch = pinch
        self.startGestures = startGestures
        self.stopGestures = stopGestures
        self.recoverInterrupted = recoverInterrupted
        self.makeRecovery = makeRecovery
        self.bind = bind
        self.unbind = unbind
    }

    var enabled: Bool { defaults.bool(forKey: preference) }

    func start(confirmMerge: () -> Bool = { false }, confirmRepair: () -> Bool = { false }) throws {
        guard active == nil else { return }
        do {
            guard recoverInterrupted() else { throw ShortcutError.restoreFailed }
            try migrate(confirmMerge: confirmMerge, confirmRepair: confirmRepair)
            if enabled { try acquire() }
            else { try useDefault() }
        } catch {
            if active == nil { try? useDefault() }
            throw error
        }
    }

    private func migrate(confirmMerge: () -> Bool, confirmRepair: () -> Bool) throws {
        if defaults.object(forKey: preference) != nil {
            // The first unified switch discarded the original enabled flag
            // after a failed registration. Ask once only if it is ambiguous.
            guard !defaults.bool(forKey: checkedRecovery) else { return }
            if enabled, native.binding == .commandReturn(false) {
                // Remember the choice itself. The old "checked" flag only
                // meant that migration had run, regardless of the outcome.
                defaults.set(confirmRepair(), forKey: returnKeyboard)
            }
            defaults.set(true, forKey: checkedRecovery)
            return
        }
        let oldKey = defaults.string(forKey: "globalShortcut")
        let oldGestures = defaults.bool(forKey: "fourFingerGesture")
        let oldKeyboard = oldKey == "takeover" || oldKey == "commandReturn"
        if oldKey == "takeover" {
            switch native.binding {
            case .commandReturn(false):
                guard native.repairLegacyTakeover() else { throw ShortcutError.restoreFailed }
            case .unavailable: throw ShortcutError.unavailable
            default: break
            }
        }
        if oldKey == "commandReturn", native.binding == .commandReturn(false) {
            // The original keyboard-only version knew this was disabled
            // before takeover. Preserve that explicit baseline.
            defaults.set(false, forKey: returnKeyboard)
        }
        // Never silently expand one old opt-in to include the other control.
        defaults.set(oldKeyboard == oldGestures ? oldKeyboard : confirmMerge(), forKey: preference)
        defaults.set(true, forKey: checkedRecovery)
        defaults.removeObject(forKey: "globalShortcut")
        defaults.removeObject(forKey: "fourFingerGesture")
    }

    func setEnabled(_ enable: Bool) throws {
        if enable {
            if active != .commandReturn {
                guard recoverInterrupted() else { throw ShortcutError.restoreFailed }
                try migrate(confirmMerge: { true }, confirmRepair: { false })
                try acquire()
            }
            defaults.set(true, forKey: preference)
        } else {
            defaults.set(false, forKey: preference)
            let restored = stop()
            if restored { defaults.removeObject(forKey: returnKeyboard) }
            try useDefault()
            if !restored { throw ShortcutError.restoreFailed }
        }
    }

    func resumeAfterWake() throws {
        guard enabled else { return }
        guard stop() else { throw ShortcutError.restoreFailed }
        try start()
    }

    private func useDefault() throws {
        try bind(.standard)
        active = .standard
    }

    private func acquire() throws {
        var needed: RecoveryPlan = []
        // For an existing takeover from the previous build, an off flag
        // can be the effect of LaunchGrid itself. Restore the matching
        // shortcut unless we have an explicit keep-disabled decision.
        let shouldReturn = (defaults.object(forKey: returnKeyboard) as? Bool) ?? enabled
        let pauseKey: Bool
        let binding = native.binding
        switch (binding, native.live()) {
        case let (.commandReturn(saved), .commandReturn(live)):
            guard saved == live || shouldReturn else { throw ShortcutError.unavailable }
            if shouldReturn || live { needed.insert(.keyboard) }
            pauseKey = live
        case (.other, .other): pauseKey = false
        default: throw ShortcutError.unavailable
        }
        gesturesActive = startGestures()
        do {
            if gesturesActive {
                switch pinch.initialMode {
                case 2: needed.insert(.pinch)
                case 0: break
                default: throw ShortcutError.gestureUnavailable
                }
            }
            if !needed.isEmpty {
                guard let monitor = makeRecovery(needed) else { throw ShortcutError.recoveryUnavailable }
                recovery = monitor
                monitor.onFailure = { [weak self] in self?.lostRecovery() }
                plan = needed
            }
            if pauseKey, !native.pauseSession() { throw ShortcutError.unavailable }
            if needed.contains(.pinch), !pinch.pauseSession() { throw ShortcutError.gestureUnavailable }
            try bind(.commandReturn)
            active = .commandReturn
            if case .commandReturn = binding {
                defaults.set(needed.contains(.keyboard), forKey: returnKeyboard)
            }
        } catch {
            guard restoreControls() else { throw ShortcutError.restoreFailed }
            throw error
        }
    }

    private func lostRecovery() {
        let restored = stop()
        try? useDefault()
        onFailure?(restored ? .recoveryUnavailable : .restoreFailed)
    }

    private func restoreControls() -> Bool {
        if gesturesActive { stopGestures() }
        gesturesActive = false
        defer {
            recovery = nil
            plan = []
        }
        let restored = plan.restore(key: native, gestures: pinch)
        guard let recovery else { return restored }
        if recovery.finish() { return true }
        // A dead helper leaves an armed lease even if we restored locally.
        // Consume that record now so a later launch cannot replay it.
        guard recoverInterrupted() else { return false }
        return restored || plan.restore(key: native, gestures: pinch)
    }

    @discardableResult
    func stop() -> Bool {
        if active != nil { unbind() }
        active = nil
        return restoreControls()
    }
}
