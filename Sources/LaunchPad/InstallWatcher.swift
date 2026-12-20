import Darwin
import Foundation

/// Watch the installed bundle itself, not the files that change inside it.
@MainActor
final class InstallWatcher {
    private let source: DispatchSourceFileSystemObject
    private var onRemoval: (() -> Void)?

    init?(url: URL, onRemoval: @escaping () -> Void) {
        guard url.isFileURL, url.pathExtension.lowercased() == "app" else { return nil }
        let fd = open(url.path, O_EVTONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        var original = stat()
        guard fstat(fd, &original) == 0 else {
            close(fd)
            return nil
        }
        self.onRemoval = onRemoval
        source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.rename, .delete, .revoke], queue: .main
        )
        source.setCancelHandler { close(fd) }
        let check = { [weak self] in
            guard let self, let notify = self.onRemoval else { return }
            var current = stat()
            if lstat(url.path, &current) == 0, current.st_dev == original.st_dev,
               current.st_ino == original.st_ino { return }
            self.stop()
            notify()
        }
        // Cover a move between open() and the kernel event registration.
        source.setRegistrationHandler(handler: check)
        source.setEventHandler(handler: check)
        source.resume()
    }

    func stop() {
        onRemoval = nil
        source.cancel()
    }

    deinit { source.cancel() }
}
