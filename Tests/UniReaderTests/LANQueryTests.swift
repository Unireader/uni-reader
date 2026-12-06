import XCTest
@testable import UniReader

/// 局域网服务的查询串（清理方案 P0-39）：客户端按规矩百分号编码过的参数要解出来再用——原来原样切开，
/// 带中文 / `+` / 空格的文档 id、文件名对不上。
final class LANQueryTests: XCTestCase {
    func testQueryValuesArePercentDecoded() {
        let (path, q) = LANServer.splitQuery("/page.png?i=3&w=1440&d=%E9%AB%98%E7%AD%89%E6%95%B0%E5%AD%A6&h=ab%2Bcd%20ef")
        XCTAssertEqual(path, "/page.png")
        XCTAssertEqual(q["i"], "3")
        XCTAssertEqual(q["w"], "1440")
        XCTAssertEqual(q["d"], "高等数学", "中文解出来")
        XCTAssertEqual(q["h"], "ab+cd ef", "%2B 是加号、%20 是空格")
    }

    func testOddShapes() {
        XCTAssertEqual(LANServer.splitQuery("/info").1, [:], "没有查询串")
        XCTAssertEqual(LANServer.splitQuery("/x?").1, [:], "问号后面是空的")
        XCTAssertEqual(LANServer.splitQuery("/x?flag&a=1").1, ["a": "1"], "没有 = 的不算")
        XCTAssertEqual(LANServer.splitQuery("/x?a=1&a=2").1["a"], "2", "同名参数后一个为准")
        XCTAssertEqual(LANServer.splitQuery("/x?a=b=c").1["a"], "b=c", "值里可以有 =")
    }

    /// `/page.png` 的参数（清理方案第 56 项）：`i=` / `w=` 必带，缺了不再退回「当前页 / 1600 宽」（那是给已删的浏览器采集页留的）。
    func testPageRequestNeedsIndexAndWidth() throws {
        let r = try XCTUnwrap(LANServer.pageRequest(["i": "3", "w": "1500", "d": "书"]))
        XCTAssertEqual(r.index, 3)
        XCTAssertEqual(r.width, 2160, "宽度归到档位")
        XCTAssertEqual(r.docId, "书")
        XCTAssertEqual(LANServer.pageRequest(["i": "3", "w": "1500"])?.docId, "", "不带 d = 当前跟随的那篇")
        XCTAssertNil(LANServer.pageRequest(["w": "1440"]), "没有页号：400，不猜当前页")
        XCTAssertNil(LANServer.pageRequest(["i": "3"]), "没有宽度：400，不出 1600 宽")
        XCTAssertNil(LANServer.pageRequest(["i": "x", "w": "1440"]), "页号不是数字")
    }
}
