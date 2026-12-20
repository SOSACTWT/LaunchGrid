import Darwin
import Foundation
import ShortcutSupport

func isPipe(_ fd: Int32) -> Bool {
    var info = stat()
    return fstat(fd, &info) == 0 && (info.st_mode & S_IFMT) == S_IFIFO
}

let arguments = CommandLine.arguments
guard arguments.count == 3, arguments[1] == "--watch",
      let mask = Int(arguments[2]), (1...3).contains(mask),
      isPipe(STDIN_FILENO), isPipe(STDOUT_FILENO) else { exit(EXIT_FAILURE) }
signal(SIGPIPE, SIG_IGN)
let plan = RecoveryPlan(rawValue: mask)
guard let url = RecoveryLease.sessionURL, let lease = RecoveryLease(url: url),
      lease.arm(plan) else { exit(EXIT_FAILURE) }
let success = RecoveryChannel.watch(input: STDIN_FILENO, output: STDOUT_FILENO) {
    for attempt in 0...4 {
        if plan.restoreAfterExit(key: .system, gestures: .system) { return lease.clear() }
        if attempt < 4 { usleep(50_000) }
    }
    return false
}
lease.close()
exit(success ? EXIT_SUCCESS : EXIT_FAILURE)
