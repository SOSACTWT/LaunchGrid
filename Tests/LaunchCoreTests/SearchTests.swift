import XCTest
import LaunchCore

final class SearchTests: XCTestCase {
    func testLocalizedAppAndBundleAliases() {
        let terms = AppSearchTerms(["系统设置", "System Settings"])
        for query in ["系统", "设置", "  system seTTings", "ＳＹＳＴＥＭ", "xitongshezhi", "xtsz", "shezhi"] {
            XCTAssertNotNil(terms.rank(for: query), query)
        }
        XCTAssertNil(terms.rank(for: "日历"))
        XCTAssertNil(terms.rank(for: "syssys"))
    }

    func testMixedScriptAndToneFolding() {
        let terms = AppSearchTerms(["QQ音乐", "QQMusic"])
        for query in ["qq 音乐", "QQyinYue", "yīn yuè", "qqyy", "music"] {
            XCTAssertNotNil(terms.rank(for: query), query)
        }
    }

    func testNamesTakePriorityOverSubstringsAndTransliteration() throws {
        let names = ["微信", "企业微信", "微信开发者工具"].map { AppSearchTerms([$0]) }
        let ranks = try names.map { try XCTUnwrap($0.rank(for: "微信")) }
        XCTAssertLessThan(ranks[0], ranks[2])
        XCTAssertLessThan(ranks[2], ranks[1])
        XCTAssertNotNil(names[1].rank(for: "qywx"))
        XCTAssertLessThan(
            try XCTUnwrap(AppSearchTerms(["WX"]).rank(for: "wx")),
            try XCTUnwrap(names[0].rank(for: "wx"))
        )
    }

    func testPunctuationAndSpacing() {
        let terms = AppSearchTerms(["Café-Pro.app"])
        XCTAssertNotNil(terms.rank(for: "cafe pro"))
        XCTAssertNotNil(terms.rank(for: " "))
        XCTAssertNil(terms.rank(for: "#"))
        XCTAssertNotNil(AppSearchTerms(["BBEdit++"]).rank(for: "++"))
    }
}
