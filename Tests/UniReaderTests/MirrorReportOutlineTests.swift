import AppKit
import XCTest
@testable import UniReader

/// 离线副本同步的「合并会做什么」报告（清理方案 P0-16）：`NSOutlineView` 不持有条目、按对象身份认展开状态，
/// 数据源每被问一次就换一批新条目的话，展开的行会自己收起，最坏时表格拿着已释放的旧对象。条目要在换报告时一次建好。
final class MirrorReportOutlineTests: XCTestCase {
    @MainActor func testItemsStayTheSameObjectsAcrossQueries() {
        let report = MirrorReportOutline(textWidth: 300)
        report.show([("新增 3 条批注", ["第 1 页", "第 2 页"]), ("删除 1 本书", []), ("改了 2 条笔记", ["极限", "导数"])])
        let outline = NSOutlineView()
        func top() -> [AnyObject] {
            (0..<report.outlineView(outline, numberOfChildrenOfItem: nil)).map { report.outlineView(outline, child: $0, ofItem: nil) as AnyObject }
        }
        let first = top(), again = top()
        XCTAssertEqual(first.count, 3)
        XCTAssertTrue(zip(first, again).allSatisfy { $0 === $1 }, "再问一遍：还是同一批条目对象（展开状态才保得住）")
        let kids = (0..<report.outlineView(outline, numberOfChildrenOfItem: first[0])).map { report.outlineView(outline, child: $0, ofItem: first[0]) as AnyObject }
        let kidsAgain = (0..<report.outlineView(outline, numberOfChildrenOfItem: first[0])).map { report.outlineView(outline, child: $0, ofItem: first[0]) as AnyObject }
        XCTAssertEqual(kids.count, 2)
        XCTAssertTrue(zip(kids, kidsAgain).allSatisfy { $0 === $1 }, "细节行也是同一批对象")
        XCTAssertTrue(report.outlineView(outline, isItemExpandable: first[0]))
        XCTAssertFalse(report.outlineView(outline, isItemExpandable: first[1]), "没有细节的不可展开")
        report.show([("只剩一条", [])])
        XCTAssertEqual(top().count, 1, "换了报告：换成新的")
    }
}
