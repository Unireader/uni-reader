import AppKit
import XCTest
@testable import UniReader
import UniCore

/// `@` 候选的单元格复用（清理方案 P0-29）：原来带了符号名、系统却没有这个符号时不换图，图标留着上一行的。
final class AgentMentionCellTests: XCTestCase {
    @MainActor private func icon(_ cell: NSView) -> NSImage? {
        func find(_ v: NSView) -> NSImageView? {
            if let i = v as? NSImageView { return i }
            for s in v.subviews { if let i = find(s) { return i } }
            return nil
        }
        return find(cell)?.image
    }

    @MainActor func testAReusedCellNeverKeepsThePreviousRowsIcon() {
        let cell = AgentMentionPopup.Cell()
        cell.show(AgentMention(kind: .command, id: "c", name: "plan", detail: "", uri: "", symbol: "list.bullet"))
        let symbolIcon = icon(cell)
        XCTAssertNotNil(symbolIcon)
        // 复用到下一行：这一行写了个系统里没有的符号名 → 退回按种类的图标，别留着上一行的
        cell.show(AgentMention(kind: .pdf, id: "d", name: "王道", detail: "", uri: "", symbol: "没有这个符号"))
        XCTAssertFalse(icon(cell) === symbolIcon, "换掉了上一行的图标")
        XCTAssertNotNil(icon(cell))
        let pdfIcon = icon(cell)
        cell.show(AgentMention(kind: .pdf, id: "e", name: "另一本", detail: "", uri: ""))
        XCTAssertTrue(icon(cell) === pdfIcon, "同种类、没写符号：同一个种类图标")
    }
}
