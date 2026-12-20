import AppKit

final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let library: Library
    private lazy var launcher = Launcher(library: library)
    private let window: NSPanel
    private var statusItem: NSStatusItem!
    private var installWatcher: InstallWatcher?
    private let takeoverItem = NSMenuItem(title: "接管原生快捷操作", action: #selector(toggleTakeover), keyEquivalent: "")
    private lazy var hotKey = HotKey { [weak self] in self?.toggle() }
    private lazy var shortcuts = ShortcutController(
        defaults: .standard, native: .system, pinch: .system,
        startGestures: trackpad.start, stopGestures: trackpad.stop,
        recoverInterrupted: ShortcutRecovery.recoverInterrupted,
        bind: hotKey.bind, unbind: hotKey.unbind
    )
    private let showItem = NSMenuItem(title: "显示启动台", action: #selector(fromMenu), keyEquivalent: "")
    private lazy var trackpad = Trackpad(onPinch: { [weak self] in self?.show() },
                                         onSpread: { [weak self] in self?.hide() })
    private var pendingOpen = true
    private var showing = false
    private var presentationID = 0
    private var focusDismissal: (click: UInt32, time: TimeInterval)?
    private let clickCount: () -> UInt32
    private var restoring = false
    private let backupItem = NSMenuItem(title: "恢复上次布局备份…", action: #selector(restoreBackup), keyEquivalent: "")

    init(library: Library, window: NSPanel, clickCount: @escaping () -> UInt32 = {
        CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown)
    }) {
        self.library = library
        self.window = window
        self.clickCount = clickCount
        super.init()
        window.contentView = launcher
        launcher.onDismiss = { [weak self] in self?.hide() }
        library.onChange = { [weak self] in
            guard let self else { return }
            if self.pendingOpen { self.show() }
            else if self.showing { self.launcher.reload() }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "LaunchGrid"
        window.level = .floating
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.hasShadow = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.delegate = self
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.animationBehavior = .none
        launcher.onRestore = { [weak self] in self?.restoreLegacy() }
        launcher.onLaunch = { [weak self] app in
            self?.hide(immediate: true)
            NSWorkspace.shared.openApplication(at: app.url, configuration: .init()) { _, error in
                if let error {
                    DispatchQueue.main.async {
                        self?.alert("无法打开“\(app.name)”", detail: error.localizedDescription)
                        self?.library.catalog.refresh()
                    }
                }
            }
        }
        installWatcher = InstallWatcher(url: Bundle.main.bundleURL) { [weak self] in
            self?.shortcuts.stop()
            NSApp.terminate(nil)
        }
        shortcuts.onFailure = { [weak self] error in
            self?.refreshShortcuts()
            self?.alert("已停止接管原生快捷操作", detail: error.localizedDescription)
        }
        configureMenu()
        do { try shortcuts.start(confirmMerge: confirmTakeover, confirmRepair: confirmShortcutRepair) }
        catch { alert("启动快捷操作失败", detail: error.localizedDescription) }
        refreshShortcuts()
        library.onError = { [weak self] message in self?.alert("布局存储", detail: message) }
        library.catalog.refresh()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(wokeUp),
            name: NSWorkspace.didWakeNotification, object: nil)
    }

    private func configureMenu() {
        let menu = NSMenu()
        showItem.target = self
        menu.addItem(showItem)
        takeoverItem.target = self
        menu.addItem(takeoverItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "重新扫描应用", action: #selector(rescan), keyEquivalent: "").target = self
        menu.addItem(.separator())
        let restore = menu.addItem(withTitle: "恢复旧版启动台布局…", action: #selector(restoreLegacy), keyEquivalent: "r")
        restore.keyEquivalentModifierMask = [.command, .shift]
        restore.target = self
        backupItem.target = self
        backupItem.isHidden = !library.hasBackup
        menu.addItem(backupItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 LaunchGrid", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "square.grid.3x3.fill", accessibilityDescription: "LaunchGrid")
        statusItem.button?.toolTip = "LaunchGrid"
        statusItem.menu = menu
    }

    @objc private func rescan() { library.catalog.refresh() }
    @objc private func fromMenu() { show() }

    private func refreshShortcuts() {
        showItem.title = shortcuts.active.map { "显示启动台     " + $0.label } ?? "显示启动台（快捷键不可用）"
        if shortcuts.active == .commandReturn {
            takeoverItem.state = .on
            takeoverItem.toolTip = shortcuts.gesturesActive
                ? "⌘↩ 切换，四指捏合打开、张开收起。点按可交还系统。"
                : "⌘↩ 已启用。未检测到可用的触控板，连接后可重新开启接管。"
        } else if shortcuts.enabled {
            takeoverItem.state = .mixed
            takeoverItem.toolTip = "本次接管未成功。点按关闭后可重新开启。"
        } else {
            takeoverItem.state = .off
            takeoverItem.toolTip = "使用 ⌘↩ 和四指捏合、张开控制 LaunchGrid"
        }
    }

    private func confirmShortcutRepair() -> Bool {
        let prompt = NSAlert()
        prompt.messageText = "退出后恢复系统的 ⌘↩ 吗？"
        prompt.informativeText = """
        系统“显示 App”的 ⌘↩ 目前已关闭。上个版本接管失败时可能留下了这个状态。

        如果之前用 ⌘↩ 打开系统应用列表，请选择“恢复”。如果你原本就关了这个快捷键，请选择“保持关闭”。两种选择都可以继续用 ⌘↩ 控制 LaunchGrid。
        """
        prompt.addButton(withTitle: "恢复")
        prompt.addButton(withTitle: "保持关闭")
        prompt.window.level = .modalPanel
        return prompt.runModal() == .alertFirstButtonReturn
    }

    private func confirmTakeover() -> Bool {
        let prompt = NSAlert()
        prompt.messageText = "接管原生快捷操作？"
        prompt.informativeText = """
        按 ⌘↩ 切换 LaunchGrid。用拇指和另外三指捏合打开，张开收起。

        运行期间，其他应用将无法使用 ⌘↩，系统的四指“显示 App”和“显示桌面”会暂停。关闭接管或退出后恢复原状，下次启动会记住你的选择。

        手势识别使用非公开接口，触点只在本机即时处理。
        """
        prompt.addButton(withTitle: "接管").keyEquivalent = ""
        prompt.addButton(withTitle: "取消").keyEquivalent = "\r"
        prompt.window.level = .modalPanel
        return prompt.runModal() == .alertFirstButtonReturn
    }

    @objc private func toggleTakeover() {
        guard !restoring, !launcher.isRemoving else { return }
        let enable = !shortcuts.enabled
        guard !enable || confirmTakeover() else { return }
        defer { refreshShortcuts() }
        do {
            try shortcuts.setEnabled(enable)
            if enable && !shortcuts.gesturesActive {
                alert("已启用 ⌘↩", detail: "未检测到兼容的触控板。连接后可关闭再开启接管，重新检测四指手势。")
            }
        } catch { alert("切换原生快捷操作失败", detail: error.localizedDescription) }
    }

    @objc private func restoreLegacy() {
        guard !restoring, !launcher.isRemoving, library.ready else { return }
        restoring = true
        let base = library.catalog.baseApps
        let reopen = showing
        hide(immediate: true)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try Restoration.fromSystem(base: base) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.confirmRestore(reopen: reopen) {
                    let plan = try result.get()
                    guard RestoreDialog.confirm(plan) else { return false }
                    try self.library.apply(plan)
                    return true
                }
            }
        }
    }

    @objc private func restoreBackup() {
        guard !restoring, !launcher.isRemoving, library.ready else { return }
        restoring = true
        let reopen = showing
        hide(immediate: true)
        confirmRestore(reopen: reopen) {
            let prompt = NSAlert()
            prompt.messageText = "恢复上次布局备份？"
            prompt.informativeText = "当前布局会成为新的备份，之后可以再次切换回来。"
            prompt.addButton(withTitle: "恢复备份")
            prompt.addButton(withTitle: "取消")
            guard prompt.runModal() == .alertFirstButtonReturn else { return false }
            try library.restoreBackup()
            return true
        }
    }

    private func confirmRestore(reopen: Bool, operation: () throws -> Bool) {
        var changed = false
        if #available(macOS 14.0, *) { NSApp.activate() }
        else { NSApp.activate(ignoringOtherApps: true) }
        do { changed = try operation() }
        catch { alert("无法恢复布局", detail: error.localizedDescription) }
        restoring = false
        if changed {
            launcher.lastPage = 0
            backupItem.isHidden = !library.hasBackup
        }
        if changed || reopen { show() }
    }
    @objc private func wokeUp() {
        do { try shortcuts.resumeAfterWake() }
        catch { alert("无法重新接管原生快捷操作", detail: error.localizedDescription) }
        refreshShortcuts()
    }

    private func alert(_ title: String, detail: String) {
        let prompt = NSAlert()
        prompt.messageText = title
        prompt.informativeText = detail
        prompt.runModal()
    }

    private func toggle() {
        guard !restoring, !launcher.isRemoving else { return }
        if showing || pendingOpen { hide() } else { show() }
    }

    private func show() {
        guard !showing, !restoring else { return }
        guard library.ready else { pendingOpen = true; return }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        pendingOpen = false
        showing = true
        focusDismissal = nil
        presentationID &+= 1
        window.setFrame(screen.frame, display: false)
        launcher.prepare(for: screen)
        launcher.alphaValue = 0
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(launcher)
        launcher.animate(0.17) { $0.alphaValue = 1 }
        launcher.home.zoomIn(from: 1.09)
        library.catalog.refresh()
    }

    private func hide(immediate: Bool = false) {
        guard !launcher.isRemoving else { return }
        pendingOpen = false
        guard showing else { return }
        showing = false
        let closingPresentation = presentationID
        if !immediate { launcher.board.zoomIn(from: 1.07, closing: true, duration: 0.14) }
        launcher.animate(immediate ? 0 : 0.14, changes: { $0.alphaValue = 0 }) { [weak self] in
            guard let self, !self.showing, self.presentationID == closingPresentation else { return }
            self.window.orderOut(nil)
            self.launcher.reset()
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard showing, !launcher.isRemoving else { return }
        focusDismissal = (clickCount(), ProcessInfo.processInfo.systemUptime)
        hide(immediate: true)
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        guard showing, let screen = window.screen ?? NSScreen.main else { return }
        window.setFrame(screen.frame, display: false)
        launcher.prepare(for: screen)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // The panel may have lost key status earlier in this very Dock click.
        // Consume only that dismissal. A new click can reopen immediately.
        if let dismissal = focusDismissal {
            focusDismissal = nil
            if dismissal.click == clickCount(),
               ProcessInfo.processInfo.systemUptime - dismissal.time < NSEvent.doubleClickInterval {
                return false
            }
        }
        toggle()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        installWatcher?.stop()
        shortcuts.stop()
    }
}

let application = NSApplication.shared
let delegate = AppDelegate(
    library: Library(file: URL.applicationSupportDirectory.appending(path: "LaunchGrid/layout.json")),
    window: LauncherPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                          backing: .buffered, defer: true)
)
application.setActivationPolicy(.accessory)
application.delegate = delegate
application.run()
