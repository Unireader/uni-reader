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
}
