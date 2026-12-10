import AppKit
import XCTest
@testable import UniCore
@testable import UniReader

/// 「列表 + 编辑一条」管理窗（`RecordListSheetController`，清理方案 T14）：记忆、上下文两个窗口共用骨架。
final class RecordListSheetTests: XCTestCase {
    @MainActor private func host(_ vc: NSViewController) -> NSWindow {
        let w = NSWindow(contentViewController: vc)
        w.isReleasedWhenClosed = false
        _ = vc.view
        return w
    }

    @MainActor private func buttons(_ v: NSView) -> [NSButton] { ((v as? NSButton).map { [$0] } ?? []) + v.subviews.flatMap(buttons) }
    @MainActor private func textViews(_ v: NSView) -> [NSTextView] { ((v as? NSTextView).map { [$0] } ?? []) + v.subviews.flatMap(textViews) }

    @MainActor func testMemoriesEditSwitchSavesAndNewRecord() throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        _ = try ws.addAgentMemory(content: "第一条", agent: "kimi")
        _ = try ws.addAgentMemory(content: "第二条", agent: "")
        let vc = AgentMemoriesSheetController(workspace: ws)
        let w = host(vc)
        defer { w.close() }
        XCTAssertEqual(vc.table.numberOfRows, 2)
        XCTAssertEqual(vc.selectedRows, [0], "打开就选中第一条")
        let editor = try XCTUnwrap(textViews(vc.view).first)
        let first = ws.agentMemories[0]
        XCTAssertEqual(editor.string, first.content)
        XCTAssertTrue(editor.isEditable)

        // 改了不点保存、直接换选中：先存下
        editor.string = first.content + "（改过）"
        vc.textDidChange(Notification(name: NSText.didChangeNotification))
        let save = try XCTUnwrap(buttons(vc.view).first { $0.title == L("Save Changes") })
        XCTAssertTrue(save.isEnabled, "改了：保存可点")
        // 用户点另一行时表格先问 selectionShouldChange（代码里 selectRowIndexes 不问，这里照点击的顺序走）
        XCTAssertTrue(vc.selectionShouldChange(in: vc.table))
        vc.table.selectRowIndexes([1], byExtendingSelection: false)
        XCTAssertTrue(ws.agentMemories.contains { $0.content == first.content + "（改过）" }, "换选中前存下了")

        // 选两条：不可编辑
        vc.table.selectRowIndexes([0, 1], byExtendingSelection: false)
        XCTAssertFalse(editor.isEditable)

        // 新建一条
        let new = try XCTUnwrap(buttons(vc.view).first { $0.title == L("New Memory") })
        NSApp.sendAction(new.action!, to: new.target, from: new)
        XCTAssertTrue(vc.addingNew, "在写新的")
        XCTAssertTrue(editor.isEditable, "可写")
        XCTAssertEqual(editor.string, "", "空着")
        editor.string = "新写的一条"
        vc.textDidChange(Notification(name: NSText.didChangeNotification))
        XCTAssertTrue(save.isEnabled)
        NSApp.sendAction(save.action!, to: save.target, from: save)
        XCTAssertEqual(ws.agentMemories.count, 3)
        XCTAssertTrue(ws.agentMemories.contains { $0.content == "新写的一条" })
        XCTAssertFalse(vc.addingNew)
    }

    @MainActor func testContextsRefuseEmptyTitle() throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        _ = try ws.addAgentContext(title: "上次的活", summary: "摘要", agent: "kimi", sessionId: "")
        let vc = AgentContextsSheetController(workspace: ws)
        let w = host(vc)
        defer { w.close() }
        XCTAssertEqual(vc.selectedRows, [0])
        func fields(_ v: NSView) -> [NSTextField] { ((v as? NSTextField).flatMap { $0.isEditable ? [$0] : nil } ?? []) + v.subviews.flatMap(fields) }
        let title = try XCTUnwrap(fields(vc.view).first)
        XCTAssertEqual(title.stringValue, "上次的活")
        title.stringValue = "   "
        XCTAssertFalse(vc.commitEdits(), "标题空着不存")
        XCTAssertEqual(ws.agentContexts.first?.title, "上次的活")
        title.stringValue = "改了标题"
        XCTAssertTrue(vc.commitEdits())
        XCTAssertEqual(ws.agentContexts.first?.title, "改了标题")
        let attach = try XCTUnwrap(buttons(vc.view).first { $0.title == L("Attach to This Chat") })
        XCTAssertTrue(attach.isEnabled, "选中一份：带到对话可点")
    }
}
