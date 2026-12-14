import AppKit
import XCTest
@testable import UniCore
@testable import UniReader

/// 「数据升级」（2026-12-12 用户定）：第一项是笔记里的习题长链接改短（`DataUpgrade.exerciseLinks`）。
/// 先看一遍数对不对、改了之后再看一遍是 0；开着、有没存输入的那篇按编辑器里的正文改、推回编辑器（没存的输入不丢）。
final class DataUpgradeTests: XCTestCase {
    @MainActor func testExerciseLinksAreShortenedInNotes() async throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        let p = ExercisePayload(stem: "题", options: [.init(key: "A", text: "甲"), .init(key: "B", text: "乙")], answer: ["A"])
        _ = try ws.importExercises(documentId: nil, [ExerciseDraft(seq: 0, kind: .single, number: "21", section: "2024", payload: p)], source: "test")
        let e = try XCTUnwrap(ws.exercises(in: .all).first)
        let path = try XCTUnwrap(ws.folder?.path)
        let long = DeepLink(workspacePath: path, workspaceId: nil, exerciseId: e.id).absoluteString   // 老的长写法（带路径、全长 id）

        let a = try ws.createNote(named: "真题", text: "| 年份 | 题 |\n|---|---|\n| 2024 | [2024 #21](\(long)) |\n\n`\(long)`\n", in: NoteRoot.workspaceID, folder: "")
        let b = try ws.createNote(named: "无关", text: "# 没有链接\n", in: NoteRoot.workspaceID, folder: "")
        let c = try ws.createNote(named: "开着的", text: "旧\n", in: NoteRoot.workspaceID, folder: "")
        ws.refreshNotes()
        // 第三篇开在编辑器里，盘上没有链接、编辑器里有还没存的
        let view = MarkdownDocView(ref: c, workspace: ws)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.contentView = view
        defer { win.close() }
        view.text = "刚写的 [题](\(long)&redo=1)，还没存"

        let step = DataUpgrade.exerciseLinks
        let before = await step.scan(ws)
        XCTAssertEqual(before, DataUpgrade.Count(items: 2, notes: 2), "代码里的不算；开着的那篇按编辑器里的正文算")
        XCTAssertEqual(ws.noteBody(a), "| 年份 | 题 |\n|---|---|\n| 2024 | [2024 #21](\(long)) |\n\n`\(long)`\n", "看一遍不写")

        let o = await step.apply(ws)
        XCTAssertEqual(o.done, DataUpgrade.Count(items: 2, notes: 2))
        XCTAssertTrue(o.failed.isEmpty)
        let wsid = try XCTUnwrap(ws.store?.workspaceId, "工作区 UUID 当场补上了")
        let short = "unireader://open?wsid=\(wsid)&ex=\(e.id.prefix(8))"
        XCTAssertEqual(ws.noteBody(a), "| 年份 | 题 |\n|---|---|\n| 2024 | [2024 #21](\(short)) |\n\n`\(long)`\n", "只换表格里那条地址，代码里的不动")
        XCTAssertEqual(ws.noteBody(b), "# 没有链接\n", "无关的不动")
        XCTAssertEqual(view.currentText, "刚写的 [题](\(short)&redo=1)，还没存", "开着的：推回编辑器，没存的输入还在、redo 照留")
        XCTAssertEqual(ws.noteBody(c), view.currentText, "也写盘了")
        let again = await step.scan(ws)
        XCTAssertEqual(again, DataUpgrade.Count(), "再看一遍：没有要改的")
        XCTAssertEqual(ws.exercise(id: String(e.id.prefix(8)))?.id, e.id, "改出来的短链接认得出那道题")
    }

    @MainActor func testNothingToDoWithoutExercises() async throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        _ = try ws.createNote(named: "笔记", text: "[x](unireader://open?ex=09C0A673-958B-498B-B063-F4E53FC10EA1)\n", in: NoteRoot.workspaceID, folder: "")
        ws.refreshNotes()
        let c = await DataUpgrade.exerciseLinks.scan(ws)
        XCTAssertEqual(c, DataUpgrade.Count(), "工作区里没有这道题：不改（别把链接改坏）")
        XCTAssertFalse(DataUpgrade.steps.isEmpty)
    }
}
