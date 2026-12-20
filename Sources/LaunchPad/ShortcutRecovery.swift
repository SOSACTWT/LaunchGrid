import Foundation
import ShortcutSupport

/// The helper has no login item or launch agent. It lives only for the
/// duration of a takeover and acknowledges readiness before any change.
final class ShortcutRecovery {
    var onFailure: (() -> Void)?
    private var finishAction: (() -> Bool)?

    init(finish: @escaping () -> Bool) { finishAction = finish }

    static func recoverInterrupted() -> Bool {
        guard let url = RecoveryLease.sessionURL else { return false }
        guard FileManager.default.fileExists(atPath: url.path) else { return true }
        guard let lease = RecoveryLease(url: url) else { return false }
        return lease.recover { $0.restore(key: .system, gestures: .system) }
    }

    static func launch(_ plan: RecoveryPlan) -> ShortcutRecovery? {
        let process = Process(), input = Pipe(), output = Pipe()
        let bundle = Bundle.main.bundleURL
        process.executableURL = bundle.pathExtension == "app"
            ? bundle.appending(path: "Contents/Helpers/LaunchGridRecovery")
            : bundle.appending(path: "LaunchGridRecovery")
        process.arguments = ["--watch", String(plan.rawValue)]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let writer = input.fileHandleForWriting, reader = output.fileHandleForReading
        let recovery = ShortcutRecovery {
            try? writer.close()
            defer { try? reader.close() }
            return RecoveryChannel.acknowledged(reader.fileDescriptor)
        }
        process.terminationHandler = { [weak recovery] _ in
            DispatchQueue.main.async { [weak recovery] in recovery?.onFailure?() }
        }
        do { try process.run() }
        catch { return nil }
        guard RecoveryChannel.acknowledged(reader.fileDescriptor), process.isRunning else {
            try? writer.close()
            try? reader.close()
            return nil
        }
        return recovery
    }

    @discardableResult
    func finish() -> Bool {
        onFailure = nil
        defer { finishAction = nil }
        return finishAction?() ?? false
    }
}
