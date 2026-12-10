import AppKit
import MarkdownEngineNative
import XCTest
@testable import UniReader

/// Markdown 笔记里的表格（`MARKDOWN-NOTES-PLAN.md` §18 第 160 条、§19 第 161 条、§24，原写「待用户实测」；按新引擎重核）。
/// 第 159 条「拖选进表格整张表被选中」新引擎是另一套规矩（选区停在指针那一格的字上），待定，见 `records/MANUAL-CHECKS-TRIAGE.md`。
/// 直接用引擎包的公开接口量：排版（`layout(width:)`）、文字所在的矩形（`rangeRects`）、点上去是哪个字 / 哪个链接、鼠标拖选后的选区。
/// 纯观感（颜色、圆角、动画）不在这里。
@MainActor
final class MarkdownTableTests: XCTestCase {
    private func engine(_ text: String, width: CGFloat, editable: Bool = true) -> MDEngine {
        let e = MDEngine(dark: false, baseSize: 15)
        e.setEditable(editable, revealMarkers: false)
        e.setText(text)
        e.layout(width: width)
        return e
    }
    private func range(_ e: MDEngine, _ s: String) -> NSRange { (e.source as NSString).range(of: s) }
    private func mid(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }

    /// 160：长笔记拖窗口宽度跟手（每次改宽重排的耗时）、停手后的文档高度 = 直接按那个宽度打开的高度（滚动条长度就对）。
    func testResizingALongNoteIsQuickAndEndsAtTheRightHeight() {
        let para = "这是长笔记里的一段，中英混排 mixed text，还有一个 | 表 | 格 | 之外的竖线。"
        let text = (0..<400).map { "## 第 \($0) 节\n\n\(para)\n\n| 甲 | 乙 |\n|---|---|\n| \($0) | 值 |\n" }.joined(separator: "\n")
        let e = engine(text, width: 700)
        var worst = 0.0
        for w in stride(from: 690.0, through: 420.0, by: -10.0) {
            let t0 = CFAbsoluteTimeGetCurrent()
            e.layout(width: CGFloat(w))
            worst = max(worst, (CFAbsoluteTimeGetCurrent() - t0) * 1000)
        }
        let fresh = engine(text, width: 420)
        XCTAssertLessThan(worst, 120, "长笔记逐帧改宽：每次重排 \(Int(worst)) ms（Debug 线 120 ms）")
        XCTAssertEqual(e.docHeight, fresh.docHeight, accuracy: 1, "停手后的文档高度 = 直接按这个宽度打开的高度")
    }

    /// 161：中文长句的表格收进版面宽、格内折行，拖窄重折；每一行的行首不是逗号句号这类标点。
    func testLongChineseTableWrapsInsideTheWidthWithoutLeadingPunctuation() throws {
        let long = String(repeating: "这是一句很长的中文，里面有逗号、顿号；还有句号。", count: 4)
        let text = "| 名称 | 说明 | 备注 |\n|---|---|---|\n| 甲 | \(long) | \(long) |\n"
        let forbidden = Set("，。、；：！？）」』》")
        for width in [600.0, 380.0] {
            let e = engine(text, width: CGFloat(width))
            let cell = range(e, long)
            let rects = e.rangeRects(cell)
            XCTAssertGreaterThan(rects.count, 1, "宽 \(Int(width))：长句在格子里折成几行（\(rects.count) 行）")
            XCTAssertTrue(e.rangeRects(NSRange(location: 0, length: e.lengthU16)).allSatisfy { $0.maxX <= CGFloat(width) + 1 },
                          "宽 \(Int(width))：整张表收在版面宽里（不横向滚动）")
            let src = e.source as NSString
            let starts = rects.dropFirst().map { e.index(at: CGPoint(x: $0.minX + 1, y: $0.midY)) }
            let bad = starts.filter { $0 >= 0 && $0 < src.length && forbidden.contains(Character(src.substring(with: NSRange(location: $0, length: 1)))) }
            XCTAssertTrue(bad.isEmpty, "宽 \(Int(width))：折行后行首没有标点（行首在 \(starts)，犯规 \(bad)）")
        }
    }

    /// §24：表格格子里的链接——点在链接字上认得出是哪个链接，点在同一格的别处 / 别的格子上不算。
    func testLinksInsideTableCellsAreHitOnTheirText() throws {
        let text = "| 名称 | 去处 |\n|---|---|\n| 网页 | 看 [官网](https://example.com/a) 这里 |\n| 笔记 | 见 [[某篇笔记]] 吧 |\n"
        for editable in [true, false] {   // 编辑区 / 只读（Agent 面板、气泡）
            let e = engine(text, width: 600, editable: editable)
            let web = try XCTUnwrap(e.rangeRects(range(e, "官网")).first, "排出了「官网」")
            XCTAssertEqual(e.link(at: mid(web))?.target, "https://example.com/a", "\(editable ? "编辑区" : "只读")：点在链接字上认得出")
            let plain = try XCTUnwrap(e.rangeRects(range(e, "这里")).first)
            XCTAssertNil(e.link(at: mid(plain)), "\(editable ? "编辑区" : "只读")：同一格里链接外的字不算链接")
            let other = try XCTUnwrap(e.rangeRects(range(e, "网页")).first)
            XCTAssertNil(e.link(at: mid(other)), "\(editable ? "编辑区" : "只读")：别的格子不算链接")
            let wiki = try XCTUnwrap(e.rangeRects(range(e, "某篇笔记")).first)
            let hit = e.link(at: mid(wiki))
            XCTAssertTrue(hit?.kind == .wiki && hit?.target == "某篇笔记", "\(editable ? "编辑区" : "只读")：格子里的 [[笔记]] 认得出（\(String(describing: hit))）")
        }
    }
}
