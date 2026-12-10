import AppKit
import MarkdownEngineNative
import XCTest
@testable import UniReader

/// Markdown 笔记里的表格（`MARKDOWN-NOTES-PLAN.md` §18 第 160 条、§19 第 161 条、§24，原写「待用户实测」；按新引擎重核）。
/// 第 159 条按新引擎的规矩改了清单（用户 2026-12-10 定）：拖选进表格，选区停在指针那一格的字上，底色就画在选中的字上、不错位。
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
    /// `s` 在 `after` 后面第一次出现的位置。
    private func range(_ e: MDEngine, _ s: String, after: String) -> NSRange {
        let src = e.source as NSString, a = src.range(of: after)
        return src.range(of: s, options: [], range: NSRange(location: a.location, length: src.length - a.location))
    }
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

    /// 159（用户 2026-12-10 定按新引擎的规矩）：从上面那段往下拖进表格 / 从表格下面往上拖，选区停在指针那一格的字上——
    /// 选区的一头是起点那段的字、另一头正好是指针下那一格里的那个字；底色矩形就是选中那些字的矩形（不出现半张表那样错位的块）。
    func testDragIntoTableStopsAtTheCellCharacterUnderThePointer() throws {
        let text = "上面一段文字。\n\n| 甲 | 乙 |\n|---|---|\n| 一二三 | 四五六 |\n\n下面一段文字。\n"
        for editable in [true, false] {
            let what = editable ? "编辑区" : "只读"
            let e = engine(text, width: 500, editable: editable)
            let start = try XCTUnwrap(e.rangeRects(range(e, "上面")).first)
            let cell = range(e, "二")
            let target = try XCTUnwrap(e.rangeRects(cell).first)
            e.mouseDown(CGPoint(x: start.minX + 1, y: start.midY), clicks: 1, shift: false)
            e.mouseDragged(CGPoint(x: target.maxX - 1, y: target.midY))
            let sel = e.selectedRange
            XCTAssertEqual(sel.location, range(e, "上面").location, "\(what)：往下拖，选区从起点那个字开始（\(sel)）")
            let end = NSMaxRange(sel)
            XCTAssertTrue(end == cell.location || end == NSMaxRange(cell), "\(what)：往下拖，选区停在指针下那一格的「二」前后（终点 \(end)，「二」在 \(cell.location)）")
            XCTAssertLessThan(end, NSMaxRange(range(e, "四五六")), "\(what)：没把整张表选进来")
            // 底色：表格那一段被选中的字的矩形都在「一二三」那一格里，不越到别的格子
            let tableSel = NSIntersectionRange(sel, NSRange(location: range(e, "| 甲").location, length: NSMaxRange(range(e, "四五六 |")) - range(e, "| 甲").location))
            let cellBox = try XCTUnwrap(e.rangeRects(range(e, "一二三")).first)
            let headBox = try XCTUnwrap(e.rangeRects(range(e, "甲")).first)
            for r in e.rangeRects(tableSel) where r.midY > headBox.maxY {
                XCTAssertTrue(r.minX >= cellBox.minX - 2 && r.maxX <= cellBox.maxX + 2, "\(what)：表格里的底色只在选中的字上（\(r)，格子 \(cellBox)）")
            }

            // 从表格下面往上拖进表格：选区一头在下面那段，另一头在指针下那格的字
            let below = try XCTUnwrap(e.rangeRects(range(e, "文字。\n", after: "下面")).last)
            e.mouseDown(CGPoint(x: below.maxX - 1, y: below.midY), clicks: 1, shift: false)
            let up = try XCTUnwrap(e.rangeRects(range(e, "五")).first)
            e.mouseDragged(CGPoint(x: up.minX + 1, y: up.midY))
            let s2 = e.selectedRange, five = range(e, "五")
            XCTAssertTrue(s2.location == five.location || s2.location == NSMaxRange(five), "\(what)：往上拖，选区停在指针下那格的「五」前后（\(s2)，「五」在 \(five.location)）")
            XCTAssertGreaterThan(s2.location, range(e, "甲").location, "\(what)：往上拖也没把整张表选进来")
        }
    }
}
