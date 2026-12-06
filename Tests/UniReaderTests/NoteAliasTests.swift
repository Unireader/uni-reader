import AppKit
import XCTest
@testable import UniCore
@testable import UniReader

/// 笔记 frontmatter 的 `aliases:` 进工作区的链接解析（清理方案第 59 项，决策 7）：`[[别名]]` 指到那篇。
/// 别名的读法、登记规则与「改名不改别名」在 `UniCoreTests/NoteAliasIndexTests`，这里测 App 把它接上了（`WorkspaceManager.refreshNotes`）。
final class NoteAliasTests: XCTestCase {
    @MainActor func testFrontmatterAliasesResolveInTheWorkspace() throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        let limit = try ws.createNote(named: "函数的极限", text: "---\naliases: [极限, \"ε-δ 定义\"]\ntags: 数学\n---\n# 函数的极限\n",
                                      in: NoteRoot.workspaceID, folder: "")
        let other = try ws.createNote(named: "连续", text: "---\naliases:\n  - 连续性\n---\n见 [[极限]]\n",
                                      in: NoteRoot.workspaceID, folder: "")
        ws.refreshNotes()

        XCTAssertEqual(ws.wiki.note(for: "极限"), limit, "行内数组写法的别名")
        XCTAssertEqual(ws.wiki.note(for: "ε-δ 定义"), limit, "带引号的别名")
        XCTAssertEqual(ws.wiki.note(for: "连续性"), other, "列表写法的别名")
        XCTAssertEqual(ws.wiki.note(for: "函数的极限"), limit, "真名照旧")
        XCTAssertNil(ws.wiki.note(for: "数学"), "别的 frontmatter 键不算别名")
    }
}
