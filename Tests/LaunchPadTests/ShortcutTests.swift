import AppKit
import Carbon.HIToolbox
import XCTest
@testable import LaunchPad
@testable import ShortcutSupport

final class ShortcutTests: XCTestCase {
    // No test here registers a shortcut or writes to macOS keyboard preferences.
    private final class Fixture {
        let suite = "LaunchGridTests." + UUID().uuidString
        lazy var defaults = UserDefaults(suiteName: suite)!
        var enabled = true
        var blocked: LaunchShortcut?
        var canApply = true
        var canWrite = true
        var writes = 0
        var table: [String: Any] = [
            "160": ["enabled": true, "value": ["type": "standard", "parameters": [65535, 36, 1048576]]],
            "64": ["enabled": true, "value": ["type": "standard", "parameters": [65535, 49, 1048576]]]
        ]
        var native: NativeAppShortcut {
            NativeAppShortcut(read: { self.table }, save: { table in
                guard self.canWrite else { return false }
                self.writes += 1
                self.table = table
                return true
            }, live: { .commandReturn(self.enabled) }, apply: { enabled in
                guard self.canApply else { return false }
                self.enabled = enabled
                return true
            })
        }
        var mode = 2
        var deviceAvailable = true
        var canPauseGesture = true
        var canMonitor = true
        var listening = false
        var interruptedChecks = 0
        var registered: LaunchShortcut?
        var plans: [RecoveryPlan] = []
        weak var monitor: ShortcutRecovery?
        var exits = 0

        func disableNativeKey() {
            table["160"] = ["enabled": false, "value": ["type": "standard", "parameters": [65535, 36, 1048576]]]
            enabled = false
        }

        func controller(key: NativeAppShortcut? = nil) -> ShortcutController {
            let pinch = NativePinch(read: { self.mode }, stored: { 2 }, apply: { mode in
                guard self.canPauseGesture || mode != 0 else { return false }
                self.mode = mode
                return true
            })
            return ShortcutController(defaults: defaults, native: key ?? native, pinch: pinch, startGestures: {
                self.listening = self.deviceAvailable
                return self.listening
            }, stopGestures: { self.listening = false }, recoverInterrupted: {
                self.interruptedChecks += 1
                return self.canApply || self.plans.isEmpty
            }, makeRecovery: { plan in
                guard self.canMonitor else { return nil }
                self.plans.append(plan)
                let monitor = ShortcutRecovery { self.exits += 1; return false }
                self.monitor = monitor
                return monitor
            }, bind: { shortcut in
                if key == nil && shortcut == .commandReturn && self.enabled { throw ShortcutError.occupied(shortcut) }
                guard self.blocked != shortcut else { throw ShortcutError.occupied(shortcut) }
                self.registered = shortcut
            }, unbind: { self.registered = nil })
        }

        func start() throws -> ShortcutController {
            let controller = controller()
            try controller.start()
            return controller
        }
        deinit { defaults.removePersistentDomain(forName: suite) }
    }

    func testShortcutUsesCarbonModifiersAndMainReturn() {
        XCTAssertEqual(LaunchShortcut.commandReturn.keyCode, UInt32(kVK_Return))
        XCTAssertEqual(LaunchShortcut.commandReturn.modifiers, UInt32(cmdKey))
        XCTAssertEqual(LaunchShortcut.standard.keyCode, UInt32(kVK_Space))
        XCTAssertEqual(LaunchShortcut.standard.modifiers, UInt32(controlKey | optionKey))
    }

    func testOneSwitchTakesAndReturnsBothControlsWithoutSavingSystemSettings() throws {
        let f = Fixture()
        let before = f.table as NSDictionary
        let controller = try f.start()
        XCTAssertEqual(controller.active, .standard)
        XCTAssertFalse(f.listening)
        XCTAssertTrue(f.plans.isEmpty)
        try controller.setEnabled(true)
        XCTAssertTrue(controller.enabled)
        XCTAssertFalse(f.enabled)
        XCTAssertEqual(controller.active, .commandReturn)
        XCTAssertTrue(f.listening)
        XCTAssertEqual(f.mode, 0)
        XCTAssertEqual(f.plans, [[.keyboard, .pinch]])
        XCTAssertEqual(f.native.binding, .commandReturn(true))
        XCTAssertEqual(f.writes, 0)
        try controller.setEnabled(false)
        XCTAssertEqual(controller.active, .standard)
        XCTAssertTrue(f.enabled)
        XCTAssertFalse(f.listening)
        XCTAssertEqual(f.mode, 2)
        XCTAssertEqual(f.table as NSDictionary, before)
        XCTAssertEqual(f.exits, 1)
        controller.stop()
        XCTAssertEqual(try f.start().active, .standard)
    }

    func testRecoveryAlsoRepairsDisabledFlagMirroredBySystemDuringPause() throws {
        let f = Fixture()
        let before = f.table as NSDictionary
        let controller = try f.start()
        try controller.setEnabled(true)
        // macOS can persist a session change to AppleSymbolicHotKeys.
        f.disableNativeKey()
        XCTAssertTrue(controller.stop())
        XCTAssertTrue(f.enabled)
        XCTAssertEqual(f.table as NSDictionary, before)
        XCTAssertTrue(f.native.restoreSession())
        XCTAssertEqual(f.writes, 1)
    }

    func testHelperOnlyRestoresSavedFlagForAnOwnedKeyboard() {
        let f = Fixture()
        f.disableNativeKey()
        let pinch = NativePinch(read: { 2 }, stored: { 2 }, apply: { _ in XCTFail(); return false })
        XCTAssertTrue(RecoveryPlan.pinch.restore(key: f.native, gestures: pinch))
        XCTAssertFalse(f.enabled)
        XCTAssertTrue(RecoveryPlan.keyboard.restore(key: f.native, gestures: pinch))
        XCTAssertTrue(f.enabled)
        XCTAssertEqual(f.native.binding, .commandReturn(true))
    }

    // Reproduce a running installation of the previous combined-switch
    // build. It recorded that the check ran but lost the restore decision.
    private func previouslyCheckedTakeover() -> Fixture {
        let f = Fixture()
        f.defaults.set(true, forKey: "nativeControls")
        f.defaults.set(true, forKey: "checkedNativeShortcutRecovery")
        f.disableNativeKey()
        return f
    }

    func testPreviouslyCheckedTakeoverWithDisabledKeyArmsBothWithoutTogglingOnStartup() throws {
        let f = previouslyCheckedTakeover()
        let controller = f.controller()
        try controller.start(confirmRepair: { XCTFail("No repeat confirmation"); return false })
        XCTAssertEqual(controller.active, .commandReturn)
        XCTAssertEqual(f.plans, [[.keyboard, .pinch]])
        XCTAssertFalse(f.enabled)
        XCTAssertEqual(f.writes, 0)
        XCTAssertTrue(controller.stop())
        XCTAssertTrue(f.enabled)
        XCTAssertEqual(f.native.binding, .commandReturn(true))
        XCTAssertEqual(f.mode, 2)
        XCTAssertTrue(controller.stop())
        XCTAssertEqual(f.writes, 1)
    }

    func testCrashUsesThePlanProducedAtStartupEvenWithoutATrackpad() throws {
        for connected in [true, false] {
            let f = previouslyCheckedTakeover()
            f.deviceAvailable = connected
            let controller = try f.start()
            XCTAssertEqual(controller.active, .commandReturn)
            // Do not call stop(). Only the helper sees this recovery record.
            let plan = try XCTUnwrap(f.plans.first)
            XCTAssertEqual(plan, connected ? [.keyboard, .pinch] : [.keyboard])
            let pinch = NativePinch(read: { f.mode }, stored: { 2 }, apply: { f.mode = $0; return true })
            XCTAssertTrue(plan.restore(key: f.native, gestures: pinch))
            XCTAssertTrue(f.enabled)
            XCTAssertEqual(f.native.binding, .commandReturn(true))
            XCTAssertEqual(f.mode, 2)
        }
    }

    func testWakeAndSwitchOffDoNotForgetPreviouslyDisabledKeyboard() throws {
        let f = previouslyCheckedTakeover()
        let controller = try f.start()
        try controller.resumeAfterWake()
        XCTAssertEqual(f.plans, [[.keyboard, .pinch], [.keyboard, .pinch]])
        f.disableNativeKey()
        try controller.setEnabled(false)
        XCTAssertEqual(controller.active, .standard)
        XCTAssertTrue(f.enabled)
        XCTAssertEqual(f.native.binding, .commandReturn(true))
        XCTAssertFalse(controller.enabled)
    }

    func testOwnedShortcutHandlesSavedAndLiveStateArrivingInEitherOrder() throws {
        for live in [true, false] {
            let f = previouslyCheckedTakeover()
            if live { f.enabled = true }
            else {
                var entry = try XCTUnwrap(f.table["160"] as? [String: Any])
                entry["enabled"] = true
                f.table["160"] = entry
            }
            let controller = try f.start()
            XCTAssertEqual(f.plans, [[.keyboard, .pinch]])
            XCTAssertFalse(f.enabled)
            XCTAssertTrue(controller.stop())
            XCTAssertTrue(f.enabled)
            XCTAssertEqual(f.native.binding, .commandReturn(true))
        }
    }

    func testPreviouslyCheckedKeyboardCannotBeAcquiredWithoutRecovery() throws {
        let f = previouslyCheckedTakeover()
        f.deviceAvailable = false
        f.canMonitor = false
        let controller = f.controller()
        XCTAssertThrowsError(try controller.start())
        XCTAssertEqual(controller.active, .standard)
        XCTAssertEqual(f.writes, 0)
    }

    func testLostHelperTriggersLeaseCleanupAfterRestoringOriginalShortcut() throws {
        let f = previouslyCheckedTakeover()
        let controller = try f.start()
        let checks = f.interruptedChecks
        try XCTUnwrap(f.monitor?.onFailure)()
        XCTAssertEqual(f.interruptedChecks, checks + 1)
        XCTAssertEqual(controller.active, .standard)
        XCTAssertTrue(f.enabled)
        XCTAssertEqual(f.native.binding, .commandReturn(true))
    }

    func testChangedOrDeletedShortcutWinsEvenAfterUpgrading() throws {
        let f = previouslyCheckedTakeover()
        let controller = try f.start()
        XCTAssertEqual(f.plans.first, [.keyboard, .pinch])
        f.table.removeValue(forKey: "160")
        XCTAssertTrue(controller.stop())
        XCTAssertNil(f.table["160"])
        XCTAssertFalse(f.enabled)
        XCTAssertEqual(f.writes, 0)
    }

    func testHelperRechecksALateSystemWriteBeforeClearingKeyboardRecovery() {
        let f = Fixture()
        f.disableNativeKey()
        let pinch = NativePinch(read: { 2 }, stored: { 2 }, apply: { _ in XCTFail(); return false })
        var checked = false
        XCTAssertTrue(RecoveryPlan.keyboard.restoreAfterExit(key: f.native, gestures: pinch) {
            XCTAssertTrue(f.enabled)
            checked = true
            f.disableNativeKey()
        })
        XCTAssertTrue(checked)
        XCTAssertTrue(f.enabled)
        XCTAssertEqual(f.native.binding, .commandReturn(true))
    }

    func testHelperRecheckHonorsANewCombination() {
        let f = Fixture()
        f.disableNativeKey()
        let pinch = NativePinch(read: { 2 }, stored: { 2 }, apply: { _ in XCTFail(); return false })
        XCTAssertTrue(RecoveryPlan.keyboard.restoreAfterExit(key: f.native, gestures: pinch) {
            f.table["160"] = f.table["64"]
            f.enabled = false
        })
        XCTAssertFalse(f.enabled)
        XCTAssertEqual(f.native.binding, .other)
    }

    func testNormalQuitAndRelaunchReacquiresBoth() throws {
        let f = Fixture()
        let first = try f.start()
        try first.setEnabled(true)
        XCTAssertTrue(first.stop())
        XCTAssertTrue(first.stop())
        XCTAssertNil(f.registered)
        XCTAssertTrue(f.enabled)
        XCTAssertFalse(f.listening)
        XCTAssertEqual(f.mode, 2)
        XCTAssertEqual(f.exits, 1)
        let next = try f.start()
        XCTAssertEqual(next.active, .commandReturn)
        XCTAssertTrue(f.listening)
        XCTAssertFalse(f.enabled)
        XCTAssertEqual(f.mode, 0)
        try next.resumeAfterWake()
        XCTAssertEqual(f.plans.count, 3)
        XCTAssertTrue(next.gesturesActive)
        XCTAssertTrue(next.stop())
        XCTAssertEqual(f.exits, 3)
    }

    func testExistingDisabledControlsAreNeverReenabled() throws {
        for original in 0...3 {
            let f = Fixture()
            let plan = RecoveryPlan(rawValue: original)
            if !plan.contains(.keyboard) { f.disableNativeKey() }
            if !plan.contains(.pinch) { f.mode = 0 }
            let controller = try f.start()
            try controller.setEnabled(true)
            XCTAssertEqual(f.plans, plan.isEmpty ? [] : [plan])
            XCTAssertFalse(f.enabled)
            XCTAssertEqual(f.mode, 0)
            XCTAssertTrue(controller.stop())
            XCTAssertEqual(f.enabled, plan.contains(.keyboard))
            XCTAssertEqual(f.mode, plan.contains(.pinch) ? 2 : 0)
            XCTAssertEqual(f.writes, 0)
        }
    }

    func testAcquisitionFailuresRollBackBothAndKeepDefaultBinding() throws {
        for scenario in 0...4 {
            let f = Fixture()
            switch scenario {
            case 0: f.blocked = .commandReturn
            case 1: f.canMonitor = false
            case 2: f.canApply = false
            case 3: f.canPauseGesture = false
            default: f.mode = 1
            }
            let controller = try f.start()
            XCTAssertThrowsError(try controller.setEnabled(true))
            XCTAssertTrue(f.enabled)
            XCTAssertEqual(f.mode, scenario == 4 ? 1 : 2)
            XCTAssertFalse(f.listening)
            XCTAssertFalse(controller.enabled)
            XCTAssertEqual(f.registered, .standard)
            XCTAssertNil(f.monitor)
            XCTAssertEqual(f.writes, 0)
        }
    }

    func testUnexpectedHelperDeathRestoresControlsImmediately() throws {
        let f = Fixture()
        let controller = try f.start()
        try controller.setEnabled(true)
        var reported = false
        controller.onFailure = { _ in reported = true }
        try XCTUnwrap(f.monitor?.onFailure)()
        XCTAssertTrue(reported)
        XCTAssertEqual(controller.active, .standard)
        XCTAssertTrue(controller.enabled)
        XCTAssertTrue(f.enabled)
        XCTAssertFalse(f.listening)
        XCTAssertEqual(f.mode, 2)
    }

    func testMissingTrackpadLeavesNativeGestureUntouchedAndRetriesOnWake() throws {
        let f = Fixture()
        f.deviceAvailable = false
        let controller = try f.start()
        try controller.setEnabled(true)
        XCTAssertEqual(f.plans, [.keyboard])
        XCTAssertFalse(controller.gesturesActive)
        XCTAssertEqual(f.mode, 2)
        f.deviceAvailable = true
        try controller.resumeAfterWake()
        XCTAssertTrue(controller.gesturesActive)
        XCTAssertEqual(f.mode, 0)
        XCTAssertTrue(controller.stop())
        XCTAssertEqual(f.mode, 2)
    }

    func testNewSystemBindingIsNeverReplaced() throws {
        let f = Fixture()
        let controller = try f.start()
        try controller.setEnabled(true)
        f.table["160"] = ["enabled": false, "value": ["type": "standard", "parameters": [65535, 49, 262144]]]
        let edited = f.table as NSDictionary
        try controller.setEnabled(false)
        XCTAssertEqual(f.table as NSDictionary, edited)
        XCTAssertFalse(f.enabled)
        XCTAssertEqual(f.mode, 2)
    }

    func testMigratePreviousTakeoverRepairsSavedShortcutExactlyOnce() throws {
        let f = Fixture()
        f.defaults.set("takeover", forKey: "globalShortcut")
        f.defaults.set(true, forKey: "fourFingerGesture")
        f.disableNativeKey()
        let controller = try f.start()
        XCTAssertEqual(controller.active, .commandReturn)
        XCTAssertEqual(f.native.binding, .commandReturn(true))
        XCTAssertFalse(f.enabled)
        XCTAssertTrue(controller.gesturesActive)
        XCTAssertNil(f.defaults.object(forKey: "globalShortcut"))
        XCTAssertNil(f.defaults.object(forKey: "fourFingerGesture"))
        XCTAssertTrue(controller.stop())
        XCTAssertTrue(f.enabled)
        XCTAssertTrue(try f.start().stop())
        XCTAssertEqual(f.writes, 1)
    }

    func testUpgradeFromFailedCombinedTakeoverAsksOnceAndRespectsBothChoices() throws {
        for restore in [true, false] {
            let f = Fixture()
            f.defaults.set(true, forKey: "nativeControls")
            f.disableNativeKey()
            var prompts = 0
            let controller = f.controller()
            try controller.start(confirmRepair: { prompts += 1; return restore })
            XCTAssertEqual(controller.active, .commandReturn)
            XCTAssertFalse(f.enabled)
            XCTAssertTrue(controller.stop())
            XCTAssertEqual(f.enabled, restore)
            XCTAssertEqual(f.native.binding, .commandReturn(restore))
            try controller.start(confirmRepair: { prompts += 1; return !restore })
            XCTAssertTrue(controller.stop())
            XCTAssertEqual(prompts, 1)
            XCTAssertEqual(f.enabled, restore)
        }
    }

    func testNewInstallationNeverAsksToRepairAManuallyDisabledKey() throws {
        let f = Fixture()
        f.disableNativeKey()
        let controller = f.controller()
        try controller.start(confirmRepair: { XCTFail(); return true })
        try controller.setEnabled(true)
        XCTAssertTrue(controller.stop())
        try controller.start(confirmRepair: { XCTFail(); return true })
        XCTAssertTrue(controller.stop())
        XCTAssertFalse(f.enabled)
    }

    func testPreviouslySingleControlAsksOnceWithoutExpandingConsentSilently() throws {
        for oldKeyboard in [true, false] {
            let f = Fixture()
            f.defaults.set(oldKeyboard ? "takeover" : "standard", forKey: "globalShortcut")
            f.defaults.set(!oldKeyboard, forKey: "fourFingerGesture")
            if oldKeyboard { f.disableNativeKey() }
            var prompts = 0
            let controller = f.controller()
            try controller.start(confirmMerge: { prompts += 1; return false })
            XCTAssertTrue(f.enabled)
            XCTAssertFalse(controller.enabled)
            XCTAssertEqual(f.mode, 2)
            XCTAssertTrue(controller.stop())
            try controller.start(confirmMerge: { prompts += 1; return true })
            XCTAssertEqual(prompts, 1)
            XCTAssertEqual(controller.active, .standard)
        }
    }

    func testLegacyManualDisableSurvivesUpgradeAndFailedRepairCanRetry() throws {
        let f = Fixture()
        f.defaults.set("takeover", forKey: "globalShortcut")
        f.defaults.set(true, forKey: "fourFingerGesture")
        f.disableNativeKey()
        f.canWrite = false
        XCTAssertThrowsError(try f.start())
        XCTAssertEqual(f.defaults.string(forKey: "globalShortcut"), "takeover")
        XCTAssertNil(f.defaults.object(forKey: "nativeControls"))
        f.defaults.set("commandReturn", forKey: "globalShortcut")
        let controller = try f.start()
        XCTAssertTrue(controller.stop())
        XCTAssertEqual(f.writes, 0)
        XCTAssertFalse(f.enabled)
    }

    func testSwitchOffReturnsNativeControlsEvenIfDefaultShortcutIsUnavailable() throws {
        let f = Fixture()
        let controller = try f.start()
        try controller.setEnabled(true)
        f.blocked = .standard
        XCTAssertThrowsError(try controller.setEnabled(false))
        XCTAssertFalse(controller.enabled)
        XCTAssertNil(controller.active)
        XCTAssertTrue(f.enabled)
        XCTAssertEqual(f.mode, 2)
    }

    func testFailureRestoringKeyboardStillRestoresGestureAndReportsFailure() throws {
        let f = Fixture()
        let controller = try f.start()
        try controller.setEnabled(true)
        f.canApply = false
        XCTAssertThrowsError(try controller.setEnabled(false))
        XCTAssertEqual(f.mode, 2)
        XCTAssertFalse(f.listening)
    }

    func testDoesNotModifyAnUnrelatedShowAppsBinding() throws {
        let f = Fixture()
        f.table["160"] = ["enabled": true, "value": ["type": "standard", "parameters": [65535, 36, 1179648]]]
        let native = NativeAppShortcut(read: f.native.read, save: f.native.save, live: { .other },
                                       apply: { _ in XCTFail("Must not touch another combination"); return false })
        let controller = f.controller(key: native)
        try controller.start()
        try controller.setEnabled(true)
        XCTAssertEqual(controller.active, .commandReturn)
        try controller.setEnabled(false)
        XCTAssertEqual(f.writes, 0)
    }

    func testLiveAndStoredMismatchDoesNotWrite() throws {
        let f = Fixture()
        f.enabled = false
        let controller = try f.start()
        XCTAssertThrowsError(try controller.setEnabled(true))
        XCTAssertEqual(controller.active, .standard)
        XCTAssertEqual(f.writes, 0)
    }
}
