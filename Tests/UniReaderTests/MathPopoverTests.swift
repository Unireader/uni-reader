import AppKit
import XCTest
import MarkdownEngineNative
@testable import UniReader

/// 长公式弹出框（2026-12-14 用户要，引擎 v0.45.0 `collapseLongMath` / `onMathClick` / `replaceMath`）：
/// 打开时框里是公式源码、预览是这个公式；改了预览跟着换、写错有提示；确定写回正文、一步撤销；
/// 弹框开着时正文那一段被改掉了就不写；引用块里的多行块公式写回后每行前缀还在。
final class MathPopoverTests: XCTestCase {
    static let tex = #"1+x+\dfrac{x^2}{2!}+\cdots=\sum\limits_{n=0}^{\infty}\dfrac{x^n}{n!}"#

    /// 编辑区摆进窗口、打开长公式收起，选中 `target` 那一段后引擎认出的那个公式。
    @MainActor private func editor(_ text: String, selecting target: String) throws -> (MarkdownEditorView, MDMathClick, NSWindow) {
        let (editor, scroll) = MarkdownNoteEditor.makeCompact(fontSize: 13, placeholder: "")
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        scroll.frame = win.contentView!.bounds
        win.contentView!.addSubview(scroll)
        MarkdownLook.track(editor)
        editor.setText(text)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        editor.select((text as NSString).range(of: target), scrollToVisible: false)
        let m = try XCTUnwrap(editor.engine.selectedMath, "选中整段公式后引擎认出它是收起的长公式")
        return (editor, MDMathClick(tex: m.tex, range: m.range, texRange: m.texRange, isBlock: m.isBlock, rect: m.rect), win)
    }

    @MainActor func testEditInlineFormula() throws {
        let formula = "$" + Self.tex + "$"
        let text = "| 函数 | 展开式 |\n|---|---|\n| e^x | \(formula) |\n"
        let (editor, click, win) = try editor(text, selecting: formula)
        defer { win.close() }
        XCTAssertTrue(editor.collapseLongMath, "设置默认开：编辑区打开了长公式收起")
        XCTAssertNotNil(editor.onMathClick, "点公式接到弹出框")
        XCTAssertEqual(click.tex, Self.tex)
        XCTAssertFalse(click.isBlock)

        let p = MathPopover(click: click, editor: editor)
        _ = p.view
        XCTAssertEqual(p.field.stringValue, Self.tex, "框里是公式源码")
        XCTAssertEqual(p.preview.markdown, formula, "预览是这个公式")
        XCTAssertTrue(p.errorLabel.isHidden, "公式没错：不显示提示")

        p.field.stringValue = #"\frac{a}{"#
        p.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        XCTAssertEqual(p.preview.markdown, #"$\frac{a}{$"#, "预览跟着框里的字换")
        XCTAssertFalse(p.errorLabel.isHidden || p.errorLabel.stringValue.isEmpty, "写错了有提示：\(p.errorLabel.stringValue)")

        let original = (editor.text as NSString).substring(with: click.range)
        let new = #"e^x=\sum_{n=0}^{\infty}\frac{x^n}{n!}"#
        XCTAssertTrue(MathPopover.apply(new, click: click, original: original, in: editor), "确定：写回")
        XCTAssertEqual(editor.text, "| 函数 | 展开式 |\n|---|---|\n| e^x | $\(new)$ |\n", "只换了公式那一段")
        editor.undo(nil)
        XCTAssertEqual(editor.text, text, "一步撤销回原样")

        XCTAssertFalse(MathPopover.apply(Self.tex, click: click, original: original, in: editor), "没改：不写")
        editor.setText("改掉了\n")
        XCTAssertFalse(MathPopover.apply(new, click: click, original: original, in: editor), "弹框开着时正文变了：不写")
        XCTAssertEqual(editor.text, "改掉了\n")
    }

    @MainActor func testBlockFormulaInQuoteKeepsPrefixes() throws {
        let block = "> $$\n> " + Self.tex + "\n> $$"
        let text = "前\n\n" + block + "\n\n后\n"
        // 引擎算的整段公式从第一行的 `$$` 起（引用前缀 `> ` 不算在内）
        let (editor, click, win) = try editor(text, selecting: String(block.dropFirst(2)))
        defer { win.close() }
        XCTAssertTrue(click.isBlock)
        XCTAssertEqual(click.tex.trimmingCharacters(in: .whitespacesAndNewlines), Self.tex, "块公式的源码不带 > 前缀")

        let p = MathPopover(click: click, editor: editor)
        _ = p.view
        XCTAssertEqual(p.preview.markdown, "$$\n" + click.tex + "\n$$", "块公式按块公式预览")

        let original = (editor.text as NSString).substring(with: click.range)
        XCTAssertTrue(MathPopover.apply("a=b\n" + Self.tex, click: click, original: original, in: editor))
        XCTAssertTrue(editor.text.contains("> $$\n> a=b\n> " + Self.tex + "\n> $$"), "两行都补回了 > 前缀：\(editor.text)")
        XCTAssertTrue(editor.text.hasPrefix("前\n\n") && editor.text.hasSuffix("\n\n后\n"), "公式外面的字不动")
    }
}
