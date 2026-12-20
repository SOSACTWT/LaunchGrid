import XCTest
@testable import ShortcutSupport

final class NativePinchTests: XCTestCase {
    func testOnlyLiveFourFingerModeIsPausedAndRestoredOnce() {
        var mode = 2
        var writes: [Int] = []
        let pinch = NativePinch(read: { mode }, stored: { 2 }, apply: {
            mode = $0
            writes.append($0)
            return true
        })
        XCTAssertTrue(pinch.pauseSession())
        XCTAssertEqual(mode, 0)
        XCTAssertTrue(pinch.restoreSession())
        XCTAssertTrue(pinch.restoreSession())
        XCTAssertEqual(writes, [0, 2])
    }

    func testNewUserPreferenceWinsDuringTakeover() {
        var mode = 2, preference = 2
        let pinch = NativePinch(read: { mode }, stored: { preference }, apply: { mode = $0; return true })
        XCTAssertTrue(pinch.pauseSession())
        preference = 0
        XCTAssertTrue(pinch.restoreSession())
        XCTAssertEqual(mode, 0)
    }

    func testUnexpectedModeAndFailedReadBackNeverCountAsSuccess() {
        for mode: Int? in [nil, 0, 1, 3] {
            let pinch = NativePinch(read: { mode }, stored: { 2 }, apply: { _ in XCTFail(); return true })
            XCTAssertFalse(pinch.pauseSession())
        }
        let pinch = NativePinch(read: { 2 }, stored: { 2 }, apply: { _ in true })
        XCTAssertFalse(pinch.pauseSession())
    }

    func testPhysicalDriverMustAcknowledgeChangeEvenIfGlobalCacheChanges() {
        var cache = 2
        var pinch = NativePinch(read: { cache }, stored: { 2 }, apply: { cache = $0; return true })
        pinch.devices = { [2] }
        XCTAssertFalse(pinch.pauseSession())
        XCTAssertTrue(pinch.restoreSession())
        XCTAssertEqual(cache, 2)
        pinch.devices = { [0, 2] }
        XCTAssertNil(pinch.initialMode)
        XCTAssertFalse(pinch.pauseSession())
    }

    func testOnlyFourFingerValuesFromTheGestureDriverAreConsidered() {
        let fields = ["TrackpadFourFingerPinchGesture": 2, "TrackpadFiveFingerPinchGesture": 1, "TrackpadPinch": 1]
        let records = [["ServicePluginDebug": ["CachedProperties": fields, "Stages": [["UserPreferences": fields]]]]]
        XCTAssertEqual(NativePinch.deviceModes(in: records), [2])
    }
}
