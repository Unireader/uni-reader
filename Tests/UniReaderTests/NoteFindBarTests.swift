import AppKit
import XCTest
@testable import UniCore
@testable import UniReader

/// 笔记的 ⌘F 是引擎编辑区自己的系统查找栏（v0.43.0 `usesFindBar`，带替换；2026-12-13 用户定）：
/// 窗格那条路（`performFind`）打开 / 收起的是笔记滚动视图上的系统查找栏，不是 PDF 那条 `FindBar`。
final class NoteFindBarTests: XCTestCase {
    @MainActor func testFindOpensTheSystemFindBarOnTheNote() throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        let ref = try ws.createNote(named: "查找", text: "# 标题\n\n事实上这一段说的是事实。\n", in: NoteRoot.workspaceID, folder: "")
        let view = MarkdownDocView(ref: ref, workspace: ws)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.contentView = view
        AppFront.orderFront(win)
        defer { win.close() }
        func spin() { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        spin()

        view.performFind(.showFindInterface)
        spin()
        let host = view.findHost
        XCTAssertTrue(host.isFindBarVisible, "⌘F：笔记滚动视图上的查找栏显示着")
        XCTAssertNotNil(host.findBarView, "查找栏是系统给的")
        XCTAssertFalse(host.findBarView is FindBar, "不是 PDF 那条自拼的")

        view.performFind(.hideFindInterface)
        spin()
        XCTAssertFalse(host.isFindBarVisible, "完成：收起")
    }
}
