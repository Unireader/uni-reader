import AppKit
import XCTest
import MarkdownEngineNative
@testable import UniCore
@testable import UniReader

/// 遮住的内容（引擎 v0.46.0 `hideContent`：`||答案||`、`> [!hide] 标题`，点小眼睛显示；2026-12-14 用户定所有地方一直打开）：
/// 编辑区、只读视图都打开；笔记里「显示全部遮住的内容 / 遮住全部」（显示菜单、右键菜单）真的展开 / 收起。
final class HiddenContentTests: XCTestCase {
    @MainActor func testEveryMarkdownViewHidesContent() {
        let (editor, _) = MarkdownNoteEditor.makeCompact(fontSize: 13, placeholder: "")
        XCTAssertTrue(editor.hideContent, "编辑区（批注、作答框、笔记）打开了遮住")
        XCTAssertTrue(StaticMarkdown.makeView(fontSize: 13).hideContent, "只读视图（气泡、解析）打开了遮住")
    }

    @MainActor func testShowAllAndHideAllInNote() throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        // 前面先铺满一屏多：遮住时高度也超过窗口，不被窗口高度兜住
        let filler = (1...40).map { "第 \($0) 段题干" }.joined(separator: "\n\n")
        let body = (1...12).map { "> 第 \($0) 行答案" }.joined(separator: "\n")
        let ref = try ws.createNote(named: "背题", text: "# 题\n\n\(filler)\n\n> [!hide] 答案\n\(body)\n\n后面\n", in: NoteRoot.workspaceID, folder: "")
        let view = MarkdownDocView(ref: ref, workspace: ws)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.contentView = view
        AppFront.orderFront(win)
        defer { win.close() }
        let editor = try XCTUnwrap(view.findHost.documentView as? MarkdownEditorView)
        func height() -> CGFloat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            view.layoutSubtreeIfNeeded()
            return editor.frame.height
        }
        let hidden = height()
        view.showAllHidden(true)
        let shown = height()
        XCTAssertGreaterThan(shown, hidden + 100, "全部显示：12 行答案展开（遮住 \(hidden)，显示 \(shown)）")
        view.showAllHidden(false)
        XCTAssertEqual(height(), hidden, accuracy: 0.5, "遮住全部：收回去")
        XCTAssertTrue(editor.text.contains("> [!hide] 答案"), "只改显示、不改正文")

        // 右键菜单里有这两项，点了就是这两个动作
        let p = editor.convert(NSPoint(x: 40, y: 20), to: nil)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: p, modifierFlags: [], timestamp: 0,
                                                    windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let menu = try XCTUnwrap(editor.menu(for: event))
        let show = try XCTUnwrap(menu.items.first { $0.title == L("Show All Hidden Content") }, "右键菜单有「显示全部遮住的内容」")
        XCTAssertNotNil(menu.items.first { $0.title == L("Hide All Hidden Content") }, "右键菜单有「遮住全部」")
        _ = (show.target as? NSObject)?.perform(show.action, with: show)
        XCTAssertEqual(height(), shown, accuracy: 0.5, "点右键菜单的「显示全部」：展开")
    }
}
