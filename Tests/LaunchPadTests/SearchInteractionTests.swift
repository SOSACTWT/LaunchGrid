import AppKit
import XCTest
@testable import LaunchPad

final class SearchInteractionTests: XCTestCase {
    private final class KeyPanel: NSPanel {
        var inputEvent: NSEvent?
        override var currentEvent: NSEvent? { inputEvent }
    }

    @MainActor
    func testLauncherIncludesItsOwnBundleOnGridAndInSearch() throws {
        _ = NSApplication.shared
        guard NSScreen.main != nil else { throw XCTSkip("Requires a macOS display") }
        // Under XCTest the host identifier differs from the installed LaunchGrid's.
        let id = try XCTUnwrap(Bundle.main.bundleIdentifier)
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let app = dir.appending(path: "LaunchGrid.app")
        let contents = app.appending(path: "Contents")
        try FileManager.default.createDirectory(at: contents.appending(path: "MacOS"), withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": id, "CFBundleName": "LaunchGrid",
                    "CFBundleExecutable": "LaunchPad", "CFBundlePackageType": "APPL"]
        try PropertyListEncoder().encode(info).write(to: contents.appending(path: "Info.plist"))
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"),
                                         to: contents.appending(path: "MacOS/LaunchPad"))
        XCTAssertEqual(Bundle(url: app)?.bundleIdentifier, id)

        let library = Library(file: dir.appending(path: "layout.json"))
        library.catalog.setSupplemental(Catalog.supplementalApps(paths: [id: app.path]))
        library.catalog.onChange?()
        let launcher = Launcher(library: library)
        launcher.home.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
        launcher.refreshHome()
        XCTAssertEqual(launcher.home.items, [id])
        launcher.search.input.stringValue = "launchgrid"
        launcher.refreshHome()
        XCTAssertEqual(launcher.home.items, [id])
        XCTAssertEqual(launcher.home.selection, 0)
    }

    @MainActor
    func testSearchSelectionReturnAndEscape() throws {
        _ = NSApplication.shared
        guard NSScreen.main != nil else { throw XCTSkip("Requires a macOS display") }
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = Library(file: dir.appending(path: "layout.json"))
        let ready = expectation(description: "Application catalog ready")
        library.onChange = { ready.fulfill() }
        library.catalog.refresh()
        wait(for: [ready], timeout: 15)
        library.onChange = nil

        let launcher = Launcher(library: library)
        let panel = KeyPanel(contentRect: CGRect(x: 0, y: 0, width: 900, height: 600),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.contentView = launcher
        let home = launcher.home
        home.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
        launcher.search.frame = CGRect(x: 0, y: 0, width: 226, height: 26)
        launcher.lastPage = library.arrangement.pages.count - 1
        let original = launcher.lastPage
        let editor = NSTextView()
        let field = launcher.search.input
        guard let query = ["a", "e", "o"].first(where: { library.catalog.search($0).count >= 2 })
        else { throw XCTSkip("Requires multiple matching apps") }
        field.stringValue = query
        editor.string = query
        launcher.refreshHome()
        let second = home.items[1]
        func command(_ selector: Selector) -> Bool {
            launcher.control(field, textView: editor, doCommandBy: selector)
        }

        var opened: String?
        launcher.onLaunch = { opened = $0.id }
        var dismissed = false
        launcher.onDismiss = { dismissed = true }
        XCTAssertEqual(home.selection, 0)
        XCTAssertTrue(command(#selector(NSResponder.moveRight(_:))))
        XCTAssertEqual(home.selection, 1)
        XCTAssertTrue(command(#selector(NSResponder.moveLeft(_:))))
        XCTAssertEqual(home.selection, 0)
        XCTAssertTrue(command(#selector(NSResponder.insertTab(_:))))
        XCTAssertEqual(home.selection, 1)
        XCTAssertFalse(command(#selector(NSResponder.moveWordLeft(_:))))
        XCTAssertFalse(command(#selector(NSResponder.moveLeftAndModifySelection(_:))))
        // A global shortcut reaching either responder must not launch a result.
        for (code, text) in [(UInt16(36), "\r"), (UInt16(76), "\u{3}")] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: .command, timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
            panel.inputEvent = event
            launcher.keyDown(with: event)
            XCTAssertNil(opened)
            XCTAssertTrue(command(#selector(NSResponder.insertNewline(_:))))
            XCTAssertNil(opened)
        }
        panel.inputEvent = nil
        XCTAssertTrue(command(#selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(opened, second)
        XCTAssertTrue(command(#selector(NSResponder.cancelOperation(_:))))
        XCTAssertFalse(dismissed)
        XCTAssertFalse(launcher.searching)
        XCTAssertEqual(home.page, original)
        editor.string = ""
        opened = nil
        XCTAssertTrue(command(#selector(NSResponder.insertNewline(_:))))
        XCTAssertNil(opened)
        XCTAssertTrue(command(#selector(NSResponder.cancelOperation(_:))))
        XCTAssertTrue(dismissed)
    }

    @MainActor
    func testInputMethodKeepsCandidateNavigationAndConfirmation() throws {
        _ = NSApplication.shared
        guard NSScreen.main != nil else { throw XCTSkip("Requires a macOS display") }
        let library = Library(file: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let launcher = Launcher(library: library)
        let field = launcher.search.input
        field.stringValue = "yin"
        let editor = NSTextView()
        editor.setMarkedText("yin", selectedRange: NSRange(location: 3, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(editor.hasMarkedText())
        for selector in [#selector(NSResponder.moveRight(_:)), #selector(NSResponder.moveDown(_:)),
                         #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.cancelOperation(_:))] {
            XCTAssertFalse(launcher.control(field, textView: editor, doCommandBy: selector))
        }
        XCTAssertEqual(field.stringValue, "yin")
    }
}
