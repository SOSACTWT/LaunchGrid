import Darwin
import Foundation

/// Only the parent owns the write end. EOF covers both orderly shutdown
/// and process death, including termination that bypasses Swift / AppKit.
package enum RecoveryChannel {
    package static func watch(input: Int32, output: Int32, restore: () -> Bool) -> Bool {
        guard send(true, to: output) else { return false }
        var byte: UInt8 = 0
        while true {
            let count = read(input, &byte, 1)
            if count == 0 || (count < 0 && errno != EINTR) { break }
        }
        let restored = restore()
        _ = send(restored, to: output) // Parent may already have gone away.
        return restored
    }

    private static func send(_ success: Bool, to fd: Int32) -> Bool {
        var byte: UInt8 = success ? 1 : 0
        while write(fd, &byte, 1) != 1 {
            if errno != EINTR { return false }
        }
        return true
    }

    package static func acknowledged(_ fd: Int32) -> Bool {
        var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        while true {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { return false }
            let result = poll(&descriptor, 1, Int32(remaining * 1000))
            if result < 0 && errno == EINTR { continue }
            guard result > 0, descriptor.revents & Int16(POLLIN) != 0 else { return false }
            var byte: UInt8 = 0
            return read(fd, &byte, 1) == 1 && byte == 1
        }
    }
}
