import Darwin
import Foundation
import Security

/// A locked, one-byte record survives simultaneous loss of the app and its
/// helper. Scope it to this boot and login so it cannot affect a new login.
package final class RecoveryLease {
    private var fd: Int32

    package static var sessionURL: URL? {
        var login: SecuritySessionId = 0
        var boot = [CChar](repeating: 0, count: 64)
        var size = boot.count
        guard SessionGetInfo(callerSecuritySession, &login, nil) == errSecSuccess,
              sysctlbyname("kern.bootsessionuuid", &boot, &size, nil, 0) == 0,
              let uuid = UUID(uuidString: String(cString: boot)) else { return nil }
        let name = "local.launchgrid.recovery.\(uuid.uuidString).\(login)"
        return FileManager.default.temporaryDirectory.appending(path: name)
    }

    package init?(url: URL, retries: Int = 20) {
        fd = open(url.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
        var info = stat()
        guard fd >= 0, fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_nlink == 1, info.st_uid == getuid() else { close(); return nil }
        for attempt in 0...retries {
            if flock(fd, LOCK_EX | LOCK_NB) == 0 { return }
            guard errno == EWOULDBLOCK, attempt < retries else { close(); return nil }
            usleep(20_000)
        }
    }

    package func arm(_ plan: RecoveryPlan) -> Bool {
        guard !plan.isEmpty, plan.isSubset(of: [.keyboard, .pinch]), lseek(fd, 0, SEEK_END) == 0 else { return false }
        var value = UInt8(plan.rawValue)
        return pwrite(fd, &value, 1, 0) == 1
    }

    package func recover(_ restore: (RecoveryPlan) -> Bool) -> Bool {
        let length = lseek(fd, 0, SEEK_END)
        if length == 0 { return true }
        var value: UInt8 = 0
        guard length == 1, pread(fd, &value, 1, 0) == 1, (1...3).contains(value) else { return false }
        return restore(RecoveryPlan(rawValue: Int(value))) && clear()
    }

    package func clear() -> Bool { ftruncate(fd, 0) == 0 }

    package func close() {
        if fd >= 0 { Darwin.close(fd); fd = -1 }
    }

    deinit { close() }
}
