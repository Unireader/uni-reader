#if DEBUG
import AppKit
import UniCore

/// Agent 给笔记改名 / 挪地方时开着的界面（`MARKDOWN-NOTES-PLAN.md §15` 127、130，`§16` 131、132，原写「待用户实测」；
/// 分拣见 `records/MANUAL-CHECKS-TRIAGE.md`）。走真工具 `rename_markdown` / `move_markdown_folder`：
/// 刚打的字不丢、编辑区不关；只改大小写也能改、两个标签都跟；挪进引用目录（vault）原文件不留；挪目录手动顺序还在。
@MainActor
enum MCPNoteMoveCases {
    static func noteMoves(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let ws = x.ws, fm = FileManager.default
        let ctx = MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: true)
        func call(_ name: String, _ a: MCPObject) async throws -> MCPObject {
            let r = try await x.app.mcp.catalog.call(name: name, arguments: a.merging(["workspace": ws.folder?.path ?? ""]) { l, _ in l }, context: ctx)
            if r["isError"] as? Bool == true {
                throw SelfTestFailure("\(name) 报错：\(((r["content"] as? [MCPObject])?.first?["text"] as? String) ?? "?")")
            }
            return (r["structuredContent"] as? MCPObject) ?? [:]
        }
        let tag = String(UUID().uuidString.prefix(4)).lowercased()
        var spawned: [ReaderWindowController] = []
        var cleanup: [NoteRef] = []
        defer {
            for c in spawned { x.dismiss(c) }
            x.c.tabs.focusWindow()
            for r in cleanup { if let u = ws.noteURL(r) { try? fm.trashItem(at: u, resultingItemURL: nil) } }
            ws.refreshNotes()
        }
        func tab(showing ref: NoteRef) throws -> (ReaderWindowController, DocTabModel) {
            guard let c = delegate.spawnTab(after: x.c.tabs, select: true) else { throw SelfTestFailure("开不了标签") }
            spawned.append(c)
            c.tabs.tab.openMarkdown(ref)
            return (c, c.tabs.tab)
        }

        // 127：刚打字就让 Agent 改名：标签不关、编辑区还是那一个、字还在、标题新、文件名变
        let n1 = try ws.createNote(title: "自测改名打字\(tag)")
        let (c1, t1) = try tab(showing: n1)
        var eds: [MarkdownDocView] = []
        _ = await x.wait(3) { eds = c1.window.map(MarkdownDocView.selfTestEditors) ?? []; return !eds.isEmpty }
        guard let ed = eds.first else { throw SelfTestFailure("编辑区没出来") }
        ed.text = "刚打的字，还没停手"
        let r1 = try await call("rename_markdown", ["note_ref": n1.title, "title": "自测改名打字新\(tag)"])
        await x.sleep(0.3)
        let new1 = t1.noteRef
        if let new1 { cleanup.append(new1) }
        x.check(new1?.title == "自测改名打字新\(tag)" && (r1["title"] as? String) == new1?.title, "Agent 改名：标签还开着、标题是新名字")
        x.check(ed.window === c1.window && ed.currentText == "刚打的字，还没停手", "编辑区还是那一个、刚打的字还在")
        x.check(new1.flatMap(ws.noteURL).map { fm.fileExists(atPath: $0.path) } == true && ws.noteURL(n1).map { !fm.fileExists(atPath: $0.path) } == true,
                "文件名跟着变了（旧名字的文件不在了）")
        x.check(new1.flatMap(ws.noteBody) == "刚打的字，还没停手", "改名前先存了盘：新文件里是刚打的字")

        // 130：只改大小写；同一篇开在两个标签里，两处都跟、都不关
        let n2 = try ws.createNote(title: "selftest-case-\(tag)")
        let (_, t2a) = try tab(showing: n2)
        let (_, t2b) = try tab(showing: n2)
        _ = try await call("rename_markdown", ["note_ref": n2.title, "title": "SELFTEST-CASE-\(tag.uppercased())"])
        await x.sleep(0.3)
        if let r = t2a.noteRef { cleanup.append(r) }
        x.check(t2a.noteRef?.title == "SELFTEST-CASE-\(tag.uppercased())" && t2b.noteRef == t2a.noteRef,
                "只改大小写：改得了，两个标签都跟到新名字（\(t2a.noteRef?.title ?? "-") / \(t2b.noteRef?.title ?? "-")）")
        let onDisk = t2a.noteRef.flatMap(ws.noteURL).map { (try? fm.contentsOfDirectory(atPath: $0.deletingLastPathComponent().path)) ?? [] } ?? []
        x.check(onDisk.contains("SELFTEST-CASE-\(tag.uppercased()).md"), "盘上的文件名大小写也变了")

        // 131：内建笔记挪进引用目录（vault）：那边出现、内建那篇不留、标签跟过去
        let vault = x.out.appendingPathComponent("data/自测vault-\(tag)", isDirectory: true)
        try fm.createDirectory(at: vault, withIntermediateDirectories: true)
        guard let src = ws.addReferencedNotesFolder(vault) else { throw SelfTestFailure("引用不了目录") }
        defer { ws.removeReferencedNotesFolder(id: src.id) }
        let n3 = try ws.createNote(title: "自测挪进vault\(tag)")
        try ws.saveNoteBody(n3, text: "挪之前的正文")
        let oldURL3 = ws.noteURL(n3)
        let (_, t3) = try tab(showing: n3)
        _ = try await call("rename_markdown", ["note_ref": n3.title, "source": src.id])
        await x.sleep(0.3)
        x.check(fm.fileExists(atPath: vault.appendingPathComponent("自测挪进vault\(tag).md").path), "挪进引用目录：那个目录里出现了这篇")
        x.check(oldURL3.map { !fm.fileExists(atPath: $0.path) } == true, "内建那篇不留在原处")
        x.check(t3.noteRef?.sourceID == src.id && t3.noteRef.flatMap(ws.noteBody) == "挪之前的正文", "标签跟到引用目录里那篇、正文对")

        // 132：挪整个目录：笔记都在、标签跟过去、手动顺序还在
        let dir = "自测目录\(tag)", dir2 = "自测目录改\(tag)"
        let ns = try ["一", "二", "三"].map { try ws.createNote(title: "自测顺序\($0)\(tag)", folder: dir) }
        try ws.setNoteOrder(source: NoteRoot.workspaceID, folder: dir, relPaths: [ns[2].relPath, ns[0].relPath, ns[1].relPath])
        let (_, t4) = try tab(showing: ns[0])
        _ = try await call("move_markdown_folder", ["folder": dir, "name": dir2])
        await x.sleep(0.3)
        let order = ws.noteOrder[NoteRoot.workspaceID]?[dir2] ?? []
        let want = [ns[2], ns[0], ns[1]].map { dir2 + "/" + ($0.relPath as NSString).lastPathComponent }
        x.check(order == want, "挪目录：手动顺序还在（\(order)）")
        x.check(ns.allSatisfy { ws.noteBody(NoteRef(sourceID: NoteRoot.workspaceID, relPath: dir2 + "/" + ($0.relPath as NSString).lastPathComponent)) != nil },
                "挪目录：三篇都在新目录里")
        x.check(t4.noteRef?.relPath.hasPrefix(dir2 + "/") == true, "开着的标签跟到新目录（\(t4.noteRef?.relPath ?? "-")）")
        if let u = ws.noteURL(NoteRef(sourceID: NoteRoot.workspaceID, relPath: want[0])) { try? fm.trashItem(at: u.deletingLastPathComponent(), resultingItemURL: nil) }
    }
}
#endif
