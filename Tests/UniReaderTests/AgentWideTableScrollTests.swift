import AppKit
import MarkdownEngineNative
import UniCore
import XCTest
@testable import UniReader

/// Agent 回答里的宽表格（`ACP-AGENT-PLAN.md §19` 第 155 条，原写「待用户实测」）：横划只滚这张表，整个对话不动；
/// 竖划滚整个对话，表格不横移。长代码行引擎折行、不横滚（第二条测试）。滚轮事件用 `CGEvent` 造（只有横向 / 只有纵向的触控板事件），直接交给表格所在的只读视图。
@MainActor
final class AgentWideTableScrollTests: XCTestCase {
    private func wheel(dx: Int32, dy: Int32, at screen: CGPoint) -> NSEvent {
        let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)!
        let h = NSScreen.screens.first?.frame.height ?? 900
        cg.location = CGPoint(x: screen.x, y: h - screen.y)   // CG 的全局坐标以左上为原点
        return NSEvent(cgEvent: cg)!
    }
    private func snapshot(_ v: NSView) -> Data {
        let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
        v.cacheDisplay(in: v.bounds, to: rep)
        return rep.tiffRepresentation ?? Data()
    }

    func testSidewaysScrollsOnlyTheTableAndUpDownScrollsTheConversation() throws {
        let cols = (1...12).map { "第\($0)列很宽的表头" }
        let table = "| " + cols.joined(separator: " | ") + " |\n|" + String(repeating: "---|", count: cols.count) + "\n| "
            + cols.map { _ in "格子里的内容也不短" }.joined(separator: " | ") + " |\n"
        let reply = String(repeating: "前面的回答正文。\n\n", count: 12) + table + String(repeating: "\n后面的回答正文。\n", count: 30)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 500), styleMask: [.borderless], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.setFrameOrigin(.zero)
        defer { win.close() }
        let outer = NSScrollView(frame: win.contentView!.bounds)   // 整个对话
        outer.hasVerticalScroller = true
        let doc = FlippedView(frame: NSRect(x: 0, y: 0, width: 420, height: 10))
        outer.documentView = doc
        win.contentView?.addSubview(outer)
        let md = StaticMarkdownView(text: reply, fontSize: StaticMarkdown.bodyFontSize)
        md.frame = NSRect(x: 0, y: 0, width: 400, height: 10)
        doc.addSubview(md)
        for _ in 0..<60 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let h = md.height(forWidth: 400)
        md.frame.size.height = h
        doc.frame.size.height = h
        md.layoutSubtreeIfNeeded()
        let canvas = try XCTUnwrap(md.subviews.first as? MarkdownStaticView)
        let engine = canvas.engine
        let cell = try XCTUnwrap(engine.rangeRects((engine.source as NSString).range(of: "第1列很宽的表头")).first, "排出了表格")
        // 把表格滚进可见区
        outer.contentView.scroll(to: NSPoint(x: 0, y: max(0, cell.minY - 100)))
        outer.reflectScrolledClipView(outer.contentView)
        let pInCanvas = CGPoint(x: 200, y: cell.midY)
        let screen = win.convertPoint(toScreen: canvas.convert(pInCanvas, to: nil))
        for _ in 0..<20 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let y0 = outer.contentView.bounds.minY, look0 = snapshot(canvas)
        XCTAssertEqual(snapshot(canvas), look0, "前提：滚之前画面已经稳定（连拍两张一样）")

        canvas.scrollWheel(with: wheel(dx: -120, dy: 0, at: screen))
        XCTAssertEqual(outer.contentView.bounds.minY, y0, accuracy: 0.5, "横划：整个对话不动")
        XCTAssertNotEqual(snapshot(canvas), look0, "横划：表格横着滚了（这一块的画面变了）")
        canvas.scrollWheel(with: wheel(dx: 120, dy: 0, at: screen))
        XCTAssertEqual(snapshot(canvas), look0, "横划回去：表格回到原样（是这张表在横移，不是别的在变）")
        let look1 = snapshot(canvas)

        canvas.scrollWheel(with: wheel(dx: 0, dy: -60, at: screen))
        XCTAssertGreaterThan(outer.contentView.bounds.minY, y0 + 10, "竖划：整个对话往下滚（\(y0) → \(outer.contentView.bounds.minY)）")
        XCTAssertEqual(snapshot(canvas), look1, "竖划：表格不横移（这一块自己的画面不变）")
    }

    /// 长代码行不横滚：引擎把代码块的长行折在版面宽里（横滚的只有表格和块公式，引擎 `hscroll.rs` 文件头），
    /// 所以「横划只滚这一块」只轮得到表格。
    func testLongCodeLinesWrapInsteadOfScrolling() {
        let line = "let result = " + (1...40).map { "value\($0)" }.joined(separator: " + ")
        let e = MDEngine(dark: false, baseSize: 13)
        e.setEditable(false, revealMarkers: false)
        e.setText("```swift\n\(line)\n```\n")
        e.layout(width: 400)
        let rects = e.rangeRects((e.source as NSString).range(of: line))
        XCTAssertGreaterThan(rects.count, 1, "长代码行折成几行（\(rects.count) 行）")
        XCTAssertTrue(rects.allSatisfy { $0.maxX <= 401 }, "都收在版面宽里，不横滚")
    }

    /// `ACP-AGENT-PLAN.md §19` 第 154 条：选中一段含公式的字复制，复制出来的是 `$…$` 源码（`copy:` 写进剪贴板的就是引擎的
    /// `selectedText`，这里直接读它，不碰用户的剪贴板）；右键点在表格 / 代码块 / 普通字上，各自多出「复制表格」/「复制代码」/ 都不多，
    /// 「复制全文」一直有。
    func testCopyKeepsFormulaSourceAndContextMenuFitsWhatIsClicked() throws {
        let text = "段落一，公式 $a^2$ 在中间。\n\n```swift\nlet a = 1\n```\n\n| 甲 | 乙 |\n|---|---|\n| 1 | 2 |\n\n尾巴。"
        let md = StaticMarkdownView(text: text, fontSize: StaticMarkdown.bodyFontSize)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        defer { win.close() }
        md.frame = win.contentView!.bounds
        win.contentView?.addSubview(md)
        for _ in 0..<40 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let canvas = try XCTUnwrap(md.subviews.first as? MarkdownStaticView)
        let src = canvas.engine.source as NSString
        canvas.engine.selectedRange = src.range(of: "公式 $a^2$ 在中间")
        XCTAssertTrue(canvas.selectedText.contains("$a^2$"), "选中含公式的一段：复制出来是 $…$ 源码（\(canvas.selectedText)）")

        let copyAll = L("Copy All (Markdown)")
        let onCode = md.selfTestContextTitles(at: src.range(of: "let a = 1").location + 2)
        XCTAssertTrue(onCode.contains(L("Copy Code")) && !onCode.contains(L("Copy Table")) && onCode.contains(copyAll), "右键点在代码块上：有「复制代码」（\(onCode)）")
        let onTable = md.selfTestContextTitles(at: src.range(of: "| 1 |").location + 2)
        XCTAssertTrue(onTable.contains(L("Copy Table")) && !onTable.contains(L("Copy Code")) && onTable.contains(copyAll), "右键点在表格上：有「复制表格」（\(onTable)）")
        let onText = md.selfTestContextTitles(at: src.range(of: "尾巴").location)
        XCTAssertEqual(onText, [copyAll], "右键点在普通字上：只多「复制全文」")
    }
}
