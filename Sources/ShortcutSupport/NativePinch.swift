import Foundation
import IOKit.hidsystem

/// Session-level recognition of a four-contact pinch/spread. The raw contact
/// feed used by Trackpad is independent of the system's gesture recognizer.
package struct NativePinch {
    package let read: () -> Int?
    let stored: () -> Int?
    let apply: (Int) -> Bool

    var devices: () -> Set<Int> = { [] }

    // A single global value may be stale or differ from per-device settings.
    // Do not overwrite custom or mixed modes across multiple trackpads.
    package var initialMode: Int? {
        guard let mode = read() else { return nil }
        let modes = devices()
        guard modes.isEmpty || modes == [mode] else { return nil }
        if mode == 2, let saved = stored(), saved != 2 { return nil }
        return mode
    }

    package func pauseSession() -> Bool {
        initialMode == 2 && apply(0) && initialMode == 0
    }

    package func restoreSession() -> Bool {
        guard let mode = read() else { return false }
        if let saved = stored(), saved != 2 { return true }
        guard mode == 0 || (mode == 2 && devices().contains(0)) else { return true }
        return apply(2) && initialMode == 2
    }

    private static let parameter = "TrackpadFourFingerPinchGesture" as CFString

    private static func withConnection<T>(_ body: (io_connect_t) -> T?) -> T? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connection) == KERN_SUCCESS
        else { return nil }
        defer { IOServiceClose(connection) }
        return body(connection)
    }

    static func deviceModes(in services: [[String: Any]]) -> Set<Int> {
        var result: Set<Int> = []
        for service in services {
            guard let plugin = service["ServicePluginDebug"] as? [String: Any] else { continue }
            let stages = plugin["Stages"] as? [[String: Any]] ?? []
            let preferences = stages.compactMap { $0["UserPreferences"] as? [String: Any] }
            let cached = plugin["CachedProperties"] as? [String: Any]
            for values in preferences + [cached ?? [:]] {
                if let mode = values[parameter as String] as? NSNumber { result.insert(mode.intValue) }
            }
        }
        return result
    }

    private static func deviceModes() -> Set<Int> {
        let client = IOHIDEventSystemClientCreateSimpleClient(nil)
        let records = IOHIDEventSystemClientCopyProperty(client, "ServiceRecords" as CFString)
        return deviceModes(in: records as? [[String: Any]] ?? [])
    }

    package static let system = Self(read: {
        withConnection { connection in
            var value: Unmanaged<CFTypeRef>?
            guard IOHIDCopyCFTypeParameter(connection, parameter, &value) == KERN_SUCCESS else { return nil }
            return (value?.takeRetainedValue() as? NSNumber)?.intValue
        }
    }, stored: {
        let app = kCFPreferencesAnyApplication, user = kCFPreferencesCurrentUser, host = kCFPreferencesCurrentHost
        let key = "com.apple.trackpad.fourFingerPinchSwipeGesture" as CFString
        CFPreferencesSynchronize(app, user, host)
        return (CFPreferencesCopyValue(key, app, user, host) as? NSNumber)?.intValue
    }, apply: { value in
        let number = NSNumber(value: value)
        guard withConnection({ IOHIDSetCFTypeParameter($0, parameter, number) }) == KERN_SUCCESS else { return false }
        let modes = deviceModes()
        if !modes.isEmpty, modes != [value] {
            // Some drivers receive settings through the event service separately.
            let client = IOHIDEventSystemClientCreateSimpleClient(nil)
            _ = IOHIDEventSystemClientSetProperty(client, parameter, number)
            for _ in 0..<4 {
                if deviceModes() == [value] { return true }
                usleep(15_000)
            }
        }
        return true
    }, devices: deviceModes)
}
