import AppKit
import XCTest
import MarkdownEngineNative
@testable import UniCore
@testable import UniReader

/// 拼写检查一律关掉（2026-12-17 用户定）：引擎 v0.51.0 在主线程逐段调系统拼写检查，折叠 / 滚动后卡到转彩虹圈（PITFALLS P-MD-08）。
/// 两处建编辑区的地方（小框编辑区：批注、作答框、题目笔记；整页笔记 / 笔记小窗）都要关。
final class SpellCheckOffTests: XCTestCase {
    @MainActor func testCompactEditorHasNoSpellCheck() {
        let (editor, _) = MarkdownNoteEditor.makeCompact(fontSize: 13, placeholder: "")
        XCTAssertFalse(editor.spellCheck, "小框编辑区（批注、作答框、题目笔记）不做拼写检查")
    }

    @MainActor func testNoteEditorHasNoSpellCheck() throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        let ref = try ws.createNote(named: "拼写", text: "# 标题\n\nteh speling is rong\n", in: NoteRoot.workspaceID, folder: "")
        let view = MarkdownDocView(ref: ref, workspace: ws)
        let editor = try XCTUnwrap(view.findHost.documentView as? MarkdownEditorView)
        XCTAssertFalse(editor.spellCheck, "整页笔记 / 笔记小窗不做拼写检查")
    }
}
