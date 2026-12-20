import AppKit
import Carbon.HIToolbox
import XCTest
@testable import LaunchPad
@testable import ShortcutSupport

final class HotKeyTests: XCTestCase {
    func testOnlyDisabledNativeCommandReturnCanShareItsSlot() {
        for live in [NativeAppShortcut.Binding.other, .commandReturn(true), .commandReturn(false), .unavailable] {
            for shortcut in [LaunchShortcut.standard, .commandReturn] {
                for result in [OSStatus(noErr), OSStatus(eventInternalErr), OSStatus(eventHotKeyExistsErr)] {
                    var options: [UInt32] = []
                    let status = HotKey.register(shortcut, live: { live }) { flag in
                        options.append(flag)
                        return options.count == 1 ? result : noErr
                    }
                    let retry = result == eventHotKeyExistsErr && shortcut == .commandReturn && live == .commandReturn(false)
                    XCTAssertEqual(options, retry ? [1, 0] : [1])
                    XCTAssertEqual(status, retry ? noErr : result)
                }
            }
        }
    }

    func testSharedRegistrationFailureIsReported() {
        let status = HotKey.register(.commandReturn, live: { .commandReturn(false) }) { options in
            OSStatus(options == 0 ? eventInternalErr : eventHotKeyExistsErr)
        }
        XCTAssertEqual(status, OSStatus(eventInternalErr))
    }

    // Opt in only on a desktop with the relevant system binding already off.
    // Do not change system preferences or send keystrokes to other apps.
    @MainActor
    func testRegistrationWithDisabledSystemCommandReturn() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LAUNCHGRID_HOTKEY_CHECK"] == "1")
        _ = NSApplication.shared
        try XCTSkipUnless(NativeAppShortcut.system.live() == .commandReturn(false))
        var count = 0
        let key = HotKey { count += 1 }
        defer { key.unbind() }
        try key.bind(.commandReturn)
        var event: EventRef?
        XCTAssertEqual(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed),
                                   GetCurrentEventTime(), 0, &event), noErr)
        let pressed = try XCTUnwrap(event)
        defer { ReleaseEvent(pressed) }
        var id = EventHotKeyID(signature: 0x4C477264, id: LaunchShortcut.commandReturn.rawValue)
        XCTAssertEqual(SetEventParameter(pressed, EventParamName(kEventParamDirectObject),
                                         EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id), noErr)
        XCTAssertEqual(SendEventToEventTarget(pressed, GetApplicationEventTarget()), noErr)
        XCTAssertEqual(count, 1)
        key.unbind()
        try key.bind(.commandReturn)
        XCTAssertEqual(NativeAppShortcut.system.live(), .commandReturn(false))
    }
}
