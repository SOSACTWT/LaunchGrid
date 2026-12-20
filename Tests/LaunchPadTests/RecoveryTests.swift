import Foundation
import XCTest
@testable import ShortcutSupport

final class RecoveryTests: XCTestCase {
    func testLossOfParentPipeRestoresOnceEvenWithoutTerminationCallback() throws {
        let input = Pipe(), output = Pipe()
        let ready = expectation(description: "helper completed")
        let calls = expectation(description: "recovered once")
        DispatchQueue.global().async {
            XCTAssertTrue(RecoveryChannel.watch(input: input.fileHandleForReading.fileDescriptor,
                                                output: output.fileHandleForWriting.fileDescriptor) {
                calls.fulfill()
                return true
            })
            ready.fulfill()
        }
        XCTAssertTrue(RecoveryChannel.acknowledged(output.fileHandleForReading.fileDescriptor))
        // Closing the last writer is what the kernel does for a dead process.
        try input.fileHandleForWriting.close()
        wait(for: [calls, ready], timeout: 2)
        XCTAssertTrue(RecoveryChannel.acknowledged(output.fileHandleForReading.fileDescriptor))
    }

    func testUnavailableHelperCannotAuthorizeTakeover() throws {
        let pipe = Pipe()
        try pipe.fileHandleForWriting.close()
        XCTAssertFalse(RecoveryChannel.acknowledged(pipe.fileHandleForReading.fileDescriptor))
    }
}
