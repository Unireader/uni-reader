import AppKit
import XCTest
@testable import UniReader
import MarkdownEngineNative

/// 整页笔记里的代码块（`MARKDOWN-NOTES-PLAN.md §25` 167、169，原写「待用户实测」）。着色由引擎包做，这里测 App 的接线
/// （`MarkdownLook.applySystem` 给的那套样式）：```swift 块里的字不止一种颜色、没写语言的只有一种、换深色后颜色跟着换；
/// 以及 500 行的代码块里连着打 200 个字，每一下主线程耗时在验收线内。
@MainActor
final class MarkdownCodeBlockTests: XCTestCase {
    /// 按 App 的整页笔记样式排好一段 Markdown，返回画出来的字用到的颜色。
    private func glyphColors(_ md: String, dark: Bool) -> Set<UInt32> {
        let engine = MDEngine(dark: dark, baseSize: 15)
        MarkdownLook.applySystem(engine, appearance: NSAppearance(named: dark ? .darkAqua : .aqua)!, fontSize: 15,
                                 background: .textBackgroundColor)
        engine.setText(md)
        let h = engine.layout(width: 600)
        let list = engine.paint(y0: 0, y1: h)
        var out = Set<UInt32>()
        guard let cmds = list.cmds else { return out }
        for i in 0..<list.cmd_count where cmds[i].kind == 1 { out.insert(cmds[i].color) }   // 1 = 一串字
        return out
    }

    func testCodeBlockColoringFollowsLanguageAndAppearance() {
        let swift = "```swift\nlet answer = 42 // 注释\nfunc f() -> String { return \"hi\" }\n```\n"
        let plain = "```\nlet answer = 42 // 注释\nfunc f() -> String { return \"hi\" }\n```\n"
        let light = glyphColors(swift, dark: false), darkSet = glyphColors(swift, dark: true)
        XCTAssertGreaterThanOrEqual(light.count, 3, "```swift 块着了色：关键字 / 数字 / 字符串 / 注释不止一种颜色（\(light.count) 种）")
        XCTAssertEqual(glyphColors(plain, dark: false).count, 1, "没写语言的代码块不着色：只有一种颜色")
        XCTAssertNotEqual(light, darkSet, "换深色：代码块的颜色跟着换")
    }

    func testTypingInLongCodeBlockStaysFast() {
        let engine = MDEngine(dark: false, baseSize: 15)
        let editor = MarkdownEditorView(engine: engine)
        MarkdownLook.applySystem(engine, appearance: NSAppearance(named: .aqua)!, fontSize: 15, background: .textBackgroundColor)
        let scroll = editor.makeScrollView()
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        defer { win.close() }
        win.contentView = scroll
        let body = (0..<500).map { "    let value\($0) = compute(\($0)) * 2 // 第 \($0) 行" }.joined(separator: "\n")
        editor.setText("# 长代码\n\n```swift\n" + body + "\n```\n")
        win.contentView?.layoutSubtreeIfNeeded()
        // 光标放在代码块正中间那一行行尾
        let src = engine.substring(NSRange(location: 0, length: 10_000_000)).0 as NSString
        let mid = src.range(of: "// 第 250 行")
        editor.select(NSRange(location: mid.location + mid.length, length: 0))
        var costs: [Double] = []
        for i in 0..<200 {
            let t = CFAbsoluteTimeGetCurrent()
            editor.insertText(i % 10 == 9 ? " " : "x", replacementRange: NSRange(location: NSNotFound, length: 0))
            editor.displayIfNeeded()
            costs.append((CFAbsoluteTimeGetCurrent() - t) * 1000)
        }
        let sorted = costs.sorted()
        let p95 = sorted[Int(Double(sorted.count) * 0.95)], worst = sorted.last ?? 0
        XCTAssertLessThan(p95, 30, "500 行代码块里连打 200 字：95% 的一下在 30ms 内（\(String(format: "%.1f", p95))ms，最慢 \(String(format: "%.1f", worst))ms）")
        XCTAssertLessThan(worst, 60, "最慢的一下在 60ms 内")
        XCTAssertTrue((engine.substring(NSRange(location: 0, length: 10_000_000)).0).contains("// 第 250 行xxxxxxxxx x"), "打的字都进去了")
    }
}
