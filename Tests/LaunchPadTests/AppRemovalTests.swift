import Foundation
import XCTest
@testable import LaunchPad

final class AppRemovalTests: XCTestCase {
    // Pure path checks. These URLs are never opened or sent to the Finder.
    func testOnlyDirectChildrenOfApplicationRootsQualify() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        XCTAssertTrue(AppRemoval.isApplicationLocation(URL(fileURLWithPath: "/Applications/Example.app")))
        XCTAssertTrue(AppRemoval.isApplicationLocation(home.appending(path: "Applications/Example.app")))
        for path in ["/System/Applications/Example.app", "/Applications/Tools/Example.app",
                     "/Applications/Host.app/Contents/Helper.app", "/Applications/.Hidden.app",
                     "/Applications/Example", "/Applications-Backup/Example.app",
                     "/Volumes/External/Applications/Example.app", "/Applications/../Other/Example.app"] {
            XCTAssertFalse(AppRemoval.isApplicationLocation(URL(fileURLWithPath: path)), path)
        }
        XCTAssertFalse(AppRemoval.isApplicationLocation(home.appending(path: "Downloads/Example.app")))
        XCTAssertFalse(AppRemoval.isApplicationLocation(URL(string: "file://server/Applications/Example.app")!))
        XCTAssertFalse(AppRemoval.isApplicationLocation(URL(string: "https://example.com/Applications/Example.app")!))
    }
}
