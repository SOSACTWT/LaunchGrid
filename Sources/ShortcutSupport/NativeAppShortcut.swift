import AppKit
import Carbon.HIToolbox

/// The "Show Apps" (formerly Launchpad) binding. Never replace the user's
/// key combination or touch Spotlight search, Finder search or other shortcuts.
package struct NativeAppShortcut {
    package enum Binding: Equatable {
        case other, commandReturn(Bool), unavailable
    }

    private static let identifier: Int32 = 160
    private static let domain = "com.apple.symbolichotkeys" as CFString
    private static let preference = "AppleSymbolicHotKeys" as CFString
    private static let command = UInt32(NSEvent.ModifierFlags.command.rawValue)
    private static let entryKey = String(identifier)

    let read: () -> [String: Any]?
    let save: ([String: Any]) -> Bool
    package let live: () -> Binding
    let apply: (Bool) -> Bool

    private static func stored(_ table: [String: Any]?) -> Binding {
        guard let raw = table?[entryKey] else { return .other }
        guard let entry = raw as? [String: Any], let enabled = entry["enabled"] as? Bool,
              let value = entry["value"] as? [String: Any],
              value["type"] as? String == "standard",
              let params = value["parameters"] as? [NSNumber], params.count == 3 else { return .unavailable }
        guard params[1].intValue == kVK_Return, params[2].uint32Value == command else { return .other }
        return .commandReturn(enabled)
    }

    package var binding: Binding { Self.stored(read()) }

    // Only called with evidence of a previous takeover or a migration choice.
    package func repairLegacyTakeover() -> Bool {
        guard case .commandReturn = live() else { return false }
        return enableStoredBinding() && restoreSession()
    }

    private func enableStoredBinding() -> Bool {
        guard var table = read(), Self.stored(table) == .commandReturn(false),
              var entry = table[Self.entryKey] as? [String: Any] else { return false }
        entry["enabled"] = true
        table[Self.entryKey] = entry
        return save(table) && binding == .commandReturn(true)
    }

    package func pauseSession() -> Bool {
        // A previous takeover may have already mirrored enabled=false to
        // preferences. The live state determines whether a pause is needed.
        guard case .commandReturn = binding, live() == .commandReturn(true) else { return false }
        return apply(false) && live() == .commandReturn(false)
    }

    // Only an owned keyboard lease calls this. macOS may mirror the change
    // to the saved "enabled" flag, so that flag alone cannot prove it was
    // already disabled. A reassigned or removed shortcut always wins.
    package func restoreSession() -> Bool {
        guard let original = read() else { return false }
        switch Self.stored(original) {
        case .other: return true
        case .unavailable: return false
        case .commandReturn: break
        }
        switch live() {
        case .other: return true
        case .unavailable: return false
        case .commandReturn(false):
            guard apply(true), live() == .commandReturn(true) else { return false }
        case .commandReturn(true): break
        }
        // Re-read after the system call. Avoid a second write when macOS
        // already saved the restored flag.
        guard let current = read() else { return false }
        switch Self.stored(current) {
        case .other, .commandReturn(true): return true
        case .unavailable: return false
        case .commandReturn(false):
            return live() == .commandReturn(true) && enableStoredBinding() && live() == .commandReturn(true)
        }
    }

    package static let system: NativeAppShortcut = {
        typealias Get = @convention(c) (Int32, UnsafeMutablePointer<UInt32>, UnsafeMutablePointer<UInt32>,
                                       UnsafeMutablePointer<UInt32>) -> Int32
        typealias Enabled = @convention(c) (Int32) -> Bool
        typealias SetEnabled = @convention(c) (Int32, Bool) -> Int32
        let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY | RTLD_LOCAL)
        func resolve<T>(_ name: String, as: T.Type) -> T? {
            guard let handle, let address = dlsym(handle, name) else { return nil }
            return unsafeBitCast(address, to: T.self)
        }
        let get = resolve("CGSGetSymbolicHotKeyValue", as: Get.self)
        let isEnabled = resolve("CGSIsSymbolicHotKeyEnabled", as: Enabled.self)
        let set = resolve("CGSSetSymbolicHotKeyEnabled", as: SetEnabled.self)
        let user = kCFPreferencesCurrentUser
        let host = kCFPreferencesAnyHost
        return Self(read: {
            guard CFPreferencesSynchronize(domain, user, host) else { return nil }
            return CFPreferencesCopyValue(preference, domain, user, host) as? [String: Any]
        }, save: { table in
            CFPreferencesSetValue(preference, table as CFDictionary, domain, user, host)
            return CFPreferencesSynchronize(domain, user, host)
        }, live: {
            var character: UInt32 = 0, code: UInt32 = 0, flags: UInt32 = 0
            guard let get, let isEnabled, set != nil,
                  get(identifier, &character, &code, &flags) == 0 else { return .unavailable }
            guard code == kVK_Return, flags == command else { return .other }
            return .commandReturn(isEnabled(identifier))
        }, apply: { enabled in
            set?(identifier, enabled) == 0
        })
    }()
}
