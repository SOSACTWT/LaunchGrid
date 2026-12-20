import Foundation

/// Controls to return to macOS, including an inherited keyboard takeover.
package struct RecoveryPlan: OptionSet {
    package let rawValue: Int
    package init(rawValue: Int) { self.rawValue = rawValue }
    package static let keyboard = Self(rawValue: 1)
    package static let pinch = Self(rawValue: 2)

    package func restoreAfterExit(key: NativeAppShortcut, gestures: NativePinch,
                                  settle: () -> Void = { Thread.sleep(forTimeInterval: 0.08) }) -> Bool {
        guard restore(key: key, gestures: gestures) else { return false }
        guard contains(.keyboard) else { return true }
        // WindowServer and the stored flag may update at different times.
        // Check again in the helper before discarding the recovery record.
        settle()
        return key.restoreSession()
    }

    package func restore(key: NativeAppShortcut, gestures: NativePinch) -> Bool {
        let keyboardOK = !contains(.keyboard) || key.restoreSession()
        let gesturesOK = !contains(.pinch) || gestures.restoreSession()
        return keyboardOK && gesturesOK
    }
}
