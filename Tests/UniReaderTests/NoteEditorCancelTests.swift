import AppKit
import MarkdownEngineNative
import XCTest
@testable import UniCore
@testable import UniReader

/// PDF 文字笔记编辑器（`NoteEditorController`）按 Esc / 点取消（用户 2026-12-07：「如果有内容按下 esc 的时候要处理，提示用户是否不要内容了」）：
/// - 写了东西（和打开时不一样、不是空的）→ 不直接关，先问「不要了？」；
/// - 没改过 / 改成空的 → 直接关（没有东西会丢）；
/// - 输入法正在组字时 → 只取消这次组字，不关也不问（同习题笔记那条，Esc 先归输入法）。
/// 图片笔记的说明框（`ImageNoteEditorController`）同一套规矩（用户 2026-12-07：「图片笔记的说明编辑框：加上去」）。
final class NoteEditorCancelTests: XCTestCase {
    private var spaces: TestWorkspaces!

    override func tearDown() {
        MainActor.assumeIsolated { spaces?.cleanUp() }
        super.tearDown()
    }

    @MainActor private func make(initial: String) throws -> (NoteEditorController, NSWindow, () -> Int) {
        spaces = TestWorkspaces()
        let ws = try spaces.make()
        var cancels = 0
        let vc = NoteEditorController(.init(
            quote: "", initialText: initial, initialTypeId: nil, hasRects: false, workspace: ws,
            noteTypes: [], usageCount: { _ in 0 },
            onSave: { _ in }, onDelete: nil, onChangeTypes: { _ in }, onCancel: { cancels += 1 }))
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 600), styleMask: [.titled],
                           backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false   // 代码建的窗口关了会自己释放一次，测试结束再释放就崩
        win.contentViewController = vc
        return (vc, win, { cancels })
    }

    /// 编辑框里的引擎视图（改正文、设组字状态都直接对它做，同用户在框里打字 / 输入法组字）。
    @MainActor private func engineView(_ vc: NSViewController) -> MarkdownEditorView {
        func find(_ v: NSView) -> MarkdownEditorView? { (v as? MarkdownEditorView) ?? v.subviews.lazy.compactMap(find).first }
        return find(vc.view)!
    }

    @MainActor private func setText(_ vc: NSViewController, _ s: String) { setText(engineView(vc), s) }

    @MainActor private func setText(_ e: MarkdownEditorView, _ s: String) {
        e.replace(NSRange(location: 0, length: (e.text as NSString).length), with: s)
    }

    @MainActor func testCancelAsksOnlyWhenSomethingWouldBeLost() throws {
        let (vc, win, cancels) = try make(initial: "原来的批注")
        defer { vc.discardAlert.map { win.endSheet($0.window) }; win.close() }
        vc.cancel()
        XCTAssertEqual(cancels(), 1, "没改过：直接关")

        setText(vc, "原来的批注，又加了一句")
        vc.cancel()
        XCTAssertEqual(cancels(), 1, "改过、不是空的：先不关")
        XCTAssertNotNil(vc.discardAlert, "弹出「不要了？」")
        XCTAssertEqual(vc.discardAlert?.buttons.first?.title, L("Keep Editing"), "默认按钮（回车）是继续写")
        win.endSheet(try XCTUnwrap(vc.discardAlert).window, returnCode: .alertSecondButtonReturn)   // 点「不要了」
        XCTAssertEqual(cancels(), 2, "确认不要了：关")

        setText(vc, "  ")
        vc.cancel()
        XCTAssertEqual(cancels(), 3, "改成空的：直接关（原来的批注不动）")
    }

    @MainActor func testEscWhileComposingOnlyCancelsTheComposition() throws {
        let (vc, win, cancels) = try make(initial: "")
        defer { win.close() }
        setText(vc, "写了一半")
        engineView(vc).setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0),
                                     replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(engineView(vc).hasMarkedText())
        vc.cancel()
        XCTAssertEqual(cancels(), 0, "组字时：不关")
        XCTAssertNil(vc.discardAlert, "组字时：不问")
        XCTAssertFalse(engineView(vc).hasMarkedText(), "组字取消了")
        XCTAssertEqual(engineView(vc).text, "写了一半", "拼音字母没留在正文里")
    }

    @MainActor func testImageCaptionCancelAsksToo() throws {
        spaces = TestWorkspaces()
        let ws = try spaces.make()
        var cancels = 0
        let note = ImageNote(page: 0, anchor: .zero, image: "0", caption: "原来的说明", source: .file(name: "a.png"))
        let vc = ImageNoteEditorController(note: note, info: nil, workspace: ws, onSave: { _, _ in },
                                           onDelete: {}, onView: {}, onCancel: { cancels += 1 })
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 520), styleMask: [.titled],
                           backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.contentViewController = vc
        defer { vc.discardAlert.map { win.endSheet($0.window) }; win.close() }

        vc.cancel()
        XCTAssertEqual(cancels, 1, "没改过：直接关")
        setText(engineView(vc), "原来的说明，补一句")
        vc.cancel()
        XCTAssertEqual(cancels, 1, "改过、不是空的：先不关")
        win.endSheet(try XCTUnwrap(vc.discardAlert, "弹出「不要了？」").window, returnCode: .alertFirstButtonReturn)   // 点「继续编辑」
        XCTAssertEqual(cancels, 1, "继续编辑：不关")
        XCTAssertEqual(engineView(vc).text, "原来的说明，补一句", "写的还在")
    }
}
