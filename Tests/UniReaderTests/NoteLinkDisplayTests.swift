import AppKit
import XCTest
import MarkdownEngineNative
@testable import UniCore
@testable import UniReader

/// 笔记里的链接怎么显示（引擎 v0.41.0，2026-12-12 用户要）：
/// ① 习题链接 `unireader://…&ex=` 前面画做没做、对不对（`ExerciseLinkMarks.linkInfo`，引擎 `resolveLink` 来问）；
/// ② 编辑时链接地址收成图标（设置里能关，开着的编辑区当场跟着换）；点图标弹框改地址，写回只换地址那一段。
final class NoteLinkDisplayTests: XCTestCase {
    @MainActor func testExerciseLinkInfoFollowsProgress() throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        let p = ExercisePayload(stem: "中断响应优先级与处理优先级的区别是什么", options: [.init(key: "A", text: "甲"), .init(key: "B", text: "乙")], answer: ["A"])
        _ = try ws.importExercises(documentId: nil, [ExerciseDraft(seq: 0, kind: .single, number: "21", section: "2024", payload: p)], source: "test")
        let e = try XCTUnwrap(ws.exercises(in: .all).first)
        let link = ws.deepLink(exercise: e.id).url.absoluteString   // 和练习页「拷贝链接」、Agent 写进笔记的同一种

        var info = try XCTUnwrap(ExerciseLinkMarks.linkInfo(link, workspace: ws))
        XCTAssertTrue(info.exists)
        XCTAssertEqual(info.symbolName, "circle", "没做过")
        XCTAssertTrue(info.tooltip?.contains("中断响应") == true, "悬停有题干开头：\(info.tooltip ?? "")")

        _ = try ws.recordExerciseAttempt(id: e.id, kind: e.kind, response: ExerciseResponse(keys: ["B"]), correct: false, elapsedMs: 5)
        info = try XCTUnwrap(ExerciseLinkMarks.linkInfo(link, workspace: ws))
        XCTAssertEqual(info.symbolName, "xmark.circle.fill")
        XCTAssertEqual(info.symbolColor, .systemRed)
        _ = try ws.recordExerciseAttempt(id: e.id, kind: e.kind, response: ExerciseResponse(keys: ["A"]), correct: true, elapsedMs: 5)
        info = try XCTUnwrap(ExerciseLinkMarks.linkInfo(link, workspace: ws))
        XCTAssertEqual(info.symbolName, "checkmark.circle.fill", "最近一次对了")

        let gone = try XCTUnwrap(ExerciseLinkMarks.linkInfo("unireader://open?ex=00000000-0000-0000-0000-000000000000", workspace: ws))
        XCTAssertFalse(gone.exists, "题不在了：画灰")
        XCTAssertNil(ExerciseLinkMarks.linkInfo("unireader://open?doc=D1&page=3", workspace: ws), "别的 unireader 链接照普通链接画")
        XCTAssertNil(ExerciseLinkMarks.linkInfo("https://example.com/?ex=1", workspace: ws), "网址不管")
    }

    /// 引擎真的来问、做完题 `reloadLinks` 重问（接线没断）。
    @MainActor func testEditorAsksAndReasksAfterAnAttempt() throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        let p = ExercisePayload(stem: "题", options: [.init(key: "A", text: "甲"), .init(key: "B", text: "乙")], answer: ["A"])
        _ = try ws.importExercises(documentId: nil, [ExerciseDraft(seq: 0, kind: .single, number: "1", section: "", payload: p)], source: "test")
        let e = try XCTUnwrap(ws.exercises(in: .all).first)
        let (editor, scroll) = MarkdownNoteEditor.makeCompact(fontSize: 13, placeholder: "")
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.contentView = scroll
        defer { win.close() }
        func spin(until done: () -> Bool) {
            for _ in 0..<200 where !done() { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
        }
        let sub = ExerciseLinkMarks.install(on: editor, workspace: ws)
        defer { sub.cancel() }
        var asked: [String] = []
        let real = editor.resolveLink
        editor.resolveLink = { raw in asked.append(raw); return real?(raw) }
        editor.setText("| 题 |\n|---|\n| [2024 #1](\(ws.deepLink(exercise: e.id).url.absoluteString)) |\n")
        spin { !asked.isEmpty }
        XCTAssertFalse(asked.isEmpty, "表格里的习题链接，引擎来问了")
        asked = []
        _ = try ws.recordExerciseAttempt(id: e.id, kind: e.kind, response: ExerciseResponse(keys: ["A"]), correct: true, elapsedMs: 5)
        spin { !asked.isEmpty }   // 事件在主队列上投递
        XCTAssertFalse(asked.isEmpty, "做了一道题：重问")
    }

    @MainActor func testCollapseSettingAndAddressEdit() throws {
        let defaults = UserDefaults.standard
        let before = defaults.object(forKey: LinkURLPopover.collapseKey)
        defer { defaults.set(before, forKey: LinkURLPopover.collapseKey) }
        defaults.removeObject(forKey: LinkURLPopover.collapseKey)

        let (editor, _) = MarkdownNoteEditor.makeCompact(fontSize: 13, placeholder: "")   // 里面 `MarkdownLook.track`
        XCTAssertTrue(editor.collapseLinkURLs, "默认开")
        XCTAssertNotNil(editor.onLinkURLClick, "点地址图标接上了弹框")
        defaults.set(false, forKey: LinkURLPopover.collapseKey)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertFalse(editor.collapseLinkURLs, "设置里关掉：开着的编辑区当场跟着换")

        let old = "unireader://open?ex=E1"
        editor.setText("见 [2024 #21](\(old)) 一题")
        var changed: [String] = []
        editor.onTextChange = { changed.append($0) }
        let range = (editor.text as NSString).range(of: old)
        XCTAssertFalse(LinkURLPopover.apply(old, replacing: old, at: range, in: editor), "没改不写")
        XCTAssertFalse(LinkURLPopover.apply("  ", replacing: old, at: range, in: editor), "空的不写")
        XCTAssertTrue(LinkURLPopover.apply(" unireader://open?ex=E2 ", replacing: old, at: range, in: editor))
        XCTAssertEqual(editor.text, "见 [2024 #21](unireader://open?ex=E2) 一题", "只换地址那一段，去掉首尾空白")
        XCTAssertEqual(changed.count, 1, "照常走 onTextChange（自动存盘）")
        let r2 = (editor.text as NSString).range(of: "unireader://open?ex=E2")
        XCTAssertTrue(LinkURLPopover.apply("a b.md", replacing: "unireader://open?ex=E2", at: r2, in: editor))
        XCTAssertEqual(editor.text, "见 [2024 #21](a%20b.md) 一题", "空格写成 %20")
        XCTAssertFalse(LinkURLPopover.apply("x", replacing: "unireader://open?ex=E2", at: r2, in: editor), "那一段已经不是原地址：不写")
    }
}
