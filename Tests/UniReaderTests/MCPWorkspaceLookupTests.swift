import AppKit
import XCTest
@testable import UniCore
@testable import UniReader

/// MCP 找工作区（2026-12-12 Agent 反映：用户中途切到别的工作区窗口，按 note_ref 读原来那边的笔记就报「找不到」，
/// 之后每次都得抄完整 .unrd 路径）：`workspace` 收名字；没指定工作区时按 note_ref 去别的开着的工作区找，
/// 只有一处有就用它，好几处都有就报错并列出是哪几个。
final class MCPWorkspaceLookupTests: XCTestCase {
    private var opened: [WorkspaceManager] = []
    private var folders: [URL] = []

    @MainActor private func open(_ name: String) throws -> WorkspaceManager {
        let folder = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("\(name)-\(UInt64.random(in: 0..<1_000_000_000)).\(WorkspaceManager.packageExtension)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        folders.append(folder)
        let ws = try WorkspaceRegistry.shared.acquire(folder: folder)   // 进实例池 = MCP 看得到的「开着的工作区」
        opened.append(ws)
        return ws
    }

    @MainActor override func tearDown() {
        for ws in opened { WorkspaceRegistry.shared.release(ws) }
        opened = []
        for f in folders { try? FileManager.default.removeItem(at: f) }
        folders = []
        super.tearDown()
    }

    @MainActor func testWorkspaceByName() throws {
        let a = try open("学习区甲")
        let F = MCPFacade.shared
        let folderName = try XCTUnwrap(a.folder?.deletingPathExtension().lastPathComponent)
        XCTAssertTrue(try F.manager(workspacePath: folderName) === a, "文件夹名")
        XCTAssertTrue(try F.manager(workspacePath: folderName + ".unrd") === a, "带扩展名")
        XCTAssertTrue(try F.manager(workspacePath: folderName.uppercased()) === a, "不分大小写")
        XCTAssertTrue(try F.manager(workspacePath: a.name) === a, "显示名")
        XCTAssertTrue(try F.manager(workspacePath: a.folder!.path) === a, "路径照旧")
        XCTAssertThrowsError(try F.manager(workspacePath: "没有这个工作区")) { e in
            let m = (e as? MCPToolError)?.message ?? ""
            XCTAssertTrue(m.contains("not open") && m.contains("“\(a.name)”"), "报错列出开着的：\(m)")
        }
    }

    @MainActor func testNoteRefFoundInAnotherOpenWorkspace() throws {
        let a = try open("学习区甲"), b = try open("学习区乙")
        let only = try a.createNote(named: "只在甲", text: "# 甲\n", in: NoteRoot.workspaceID, folder: "")
        let inA = try a.createNote(named: "两边都有", text: "甲\n", in: NoteRoot.workspaceID, folder: "")
        let inB = try b.createNote(named: "两边都有", text: "乙\n", in: NoteRoot.workspaceID, folder: "")
        a.refreshNotes(); b.refreshNotes()
        XCTAssertEqual(inA.key, inB.key, "同名同位置的笔记 key 一样（这才会撞）")
        let F = MCPFacade.shared

        let (ws, ref) = try F.markdownTarget(noteRef: only.key, windowId: nil, workspacePath: nil)
        XCTAssertTrue(ws === a && ref == only, "没指定工作区：去开着的工作区里找到唯一那处")
        XCTAssertThrowsError(try F.markdownTarget(noteRef: inA.key, windowId: nil, workspacePath: nil)) { e in
            let m = (e as? MCPToolError)?.message ?? ""
            XCTAssertTrue(m.contains("several") && m.contains("“\(a.name)”") && m.contains("“\(b.name)”"), "好几处都有：报错列出来：\(m)")
        }
        let (wb, _) = try F.markdownTarget(noteRef: inB.key, windowId: nil, workspacePath: b.name)
        XCTAssertTrue(wb === b, "带工作区名字就用它")
        XCTAssertThrowsError(try F.markdownTarget(noteRef: only.key, windowId: nil, workspacePath: b.name), "指定了工作区就只在那里找")
        XCTAssertThrowsError(try F.markdownTarget(noteRef: "没有这篇.md", windowId: nil, workspacePath: nil)) { e in
            XCTAssertTrue(((e as? MCPToolError)?.message ?? "").contains("not found in any open workspace"))
        }
    }
}
