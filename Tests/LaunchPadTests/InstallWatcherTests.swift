import Foundation
import XCTest
@testable import LaunchPad

final class InstallWatcherTests: XCTestCase {
    @MainActor
    private func withBundle(_ check: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let bundle = root.appending(path: "Example.app")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try check(bundle)
    }

    @MainActor
    func testMoveThenDeleteNotifiesOnceOnMainThread() throws {
        try withBundle { bundle in
            let moved = bundle.deletingLastPathComponent().appending(path: "Moved.app")
            let removed = expectation(description: "Bundle moved away")
            removed.assertForOverFulfill = true
            let watcher = try XCTUnwrap(InstallWatcher(url: bundle) {
                XCTAssertTrue(Thread.isMainThread)
                removed.fulfill()
            })
            defer { watcher.stop() }
            try FileManager.default.moveItem(at: bundle, to: moved)
            // A replacement can already occupy the original path by the time the event arrives.
            try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: false)
            wait(for: [removed], timeout: 2)
            try FileManager.default.removeItem(at: moved)
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
    }

    @MainActor
    func testDeletingBundleNotifies() throws {
        try withBundle { bundle in
            let removed = expectation(description: "Bundle deleted")
            let watcher = try XCTUnwrap(InstallWatcher(url: bundle) { removed.fulfill() })
            defer { watcher.stop() }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            try FileManager.default.removeItem(at: bundle)
            wait(for: [removed], timeout: 2)
        }
    }

    @MainActor
    func testInternalWritesAndRemovalAfterStopAreIgnored() throws {
        try withBundle { bundle in
            let removed = expectation(description: "No removal while watching")
            removed.isInverted = true
            let watcher = try XCTUnwrap(InstallWatcher(url: bundle) { removed.fulfill() })
            let file = bundle.appending(path: "item")
            try Data([1]).write(to: file, options: .atomic)
            try Data([2]).write(to: file, options: .atomic)
            try FileManager.default.removeItem(at: file)
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            watcher.stop()
            watcher.stop()
            try FileManager.default.removeItem(at: bundle)
            wait(for: [removed], timeout: 0.15)
        }
    }
}
