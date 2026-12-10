#if DEBUG
import AppKit
import UniCore

/// 引用目录「转为导入…」（`MARKDOWN-NOTES-PLAN.md §4.3`，原写「待用户实测」；分拣见 `records/MANUAL-CHECKS-TRIAGE.md`）：
/// 引用一个目录、开一篇改几个字不停手 → 转为导入：引用那一段没了、`Notes/` 下多出同名目录、标签跟过去、刚打的字还在、原目录还在。
/// 走侧栏菜单同一串调用（先存开着的编辑区 → `convertReferenceToImported` → 开着的标签跟到新位置），确认框那一步跳过。
@MainActor
enum NoteSourceCases {
    static func convertToImported(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let ws = x.ws, fm = FileManager.default
        let dir = x.out.appendingPathComponent("data/引用目录-\(UUID().uuidString.prefix(4))", isDirectory: true)
        try fm.createDirectory(at: dir.appendingPathComponent("子目录"), withIntermediateDirectories: true)
        try "甲的原文".write(to: dir.appendingPathComponent("甲.md"), atomically: true, encoding: .utf8)
        try "乙的原文 [[甲]]".write(to: dir.appendingPathComponent("子目录/乙.md"), atomically: true, encoding: .utf8)
        guard let source = ws.addReferencedNotesFolder(dir) else { throw SelfTestFailure("引用不了目录") }
        guard let a = ws.allNotes.first(where: { $0.ref.sourceID == source.id && $0.ref.title == "甲" })?.ref else {
            throw SelfTestFailure("引用目录里的笔记没列出来")
        }
        guard let c = delegate.spawnTab(after: x.c.tabs, select: true) else { throw SelfTestFailure("开不了标签") }
        defer { x.dismiss(c); x.c.tabs.focusWindow() }
        let tab = c.tabs.tab
        tab.openMarkdown(a)
        var editors: [MarkdownDocView] = []
        _ = await x.wait(3) { editors = c.window.map(MarkdownDocView.selfTestEditors) ?? []; return !editors.isEmpty }
        guard let ed = editors.first else { throw SelfTestFailure("编辑区没出来") }
        ed.text = "甲的原文，刚打的字"          // 不停手：还没存

        // 侧栏「转为导入…」的那一串（确认框之后）
        MarkdownDocView.flushEditors(inSource: source.id, in: ws)
        let r = try ws.convertReferenceToImported(id: source.id)
        for m in r.moves { ReaderWindowController.noteMoved(from: m.from, to: m.to, in: ws) }

        x.check(r.converted && !ws.referencedNoteSources.contains { $0.id == source.id }, "转为导入：引用那一段没了")
        let newA = NoteRef(sourceID: NoteRoot.workspaceID, relPath: r.report.folderName + "/甲.md")
        let newB = NoteRef(sourceID: NoteRoot.workspaceID, relPath: r.report.folderName + "/子目录/乙.md")
        x.check(ws.noteBody(newA) == "甲的原文，刚打的字" && ws.noteBody(newB) == "乙的原文 [[甲]]",
                "Notes/\(r.report.folderName)/ 下有同样的目录结构，刚打的字跟过去了")
        x.check(tab.noteRef == newA, "开着的标签跟到新位置（\(tab.noteRef?.relPath ?? "-")）")
        x.check(fm.fileExists(atPath: dir.appendingPathComponent("甲.md").path) && fm.fileExists(atPath: dir.appendingPathComponent("子目录/乙.md").path),
                "原目录还在、文件一个没少")
        if let u = ws.noteURL(newA) { try? fm.trashItem(at: u.deletingLastPathComponent(), resultingItemURL: nil) }
        ws.refreshNotes()
    }
}
#endif

#if DEBUG
/// 侧栏「重命名…」联动改链接（`MARKDOWN-NOTES-PLAN.md §22` 清单 210、211，原写「待用户实测」）：走侧栏同一个入口 `NoteRelink.renameFromUI`。
/// 别的笔记里的链接换成新名字，`#小节`、竖线后的别名不动；引用它的那篇正开着、刚打的字没存：链接换了、字还在；开着它的标签跟过去。
@MainActor
enum NoteRenameCases {
    static func renameRelinks(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let ws = x.ws, tag = String(UUID().uuidString.prefix(4))
        let target = try ws.createNote(title: "自测改名目标\(tag)")
        let onDisk = try ws.createNote(title: "自测改名盘上\(tag)")
        let open = try ws.createNote(title: "自测改名开着\(tag)")
        try ws.saveNoteBody(onDisk, text: "见 [[自测改名目标\(tag)#小节|别名]] 与 [[自测改名目标\(tag)]]")
        try ws.saveNoteBody(open, text: "原来的一行")
        guard let cT = delegate.spawnTab(after: x.c.tabs, select: false), let cO = delegate.spawnTab(after: x.c.tabs, select: true) else {
            throw SelfTestFailure("开不了标签")
        }
        defer { x.dismiss(cT); x.dismiss(cO); x.c.tabs.focusWindow() }
        cT.tabs.tab.openMarkdown(target)
        cO.tabs.tab.openMarkdown(open)
        var editors: [MarkdownDocView] = []
        _ = await x.wait(3) { editors = cO.window.map(MarkdownDocView.selfTestEditors) ?? []; return !editors.isEmpty }
        guard let ed = editors.first else { throw SelfTestFailure("编辑区没出来") }
        ed.text = "原来的一行\n刚打的 [[自测改名目标\(tag)]] 还没存"     // 新加的链接只在编辑区里、盘上没有

        let newName = "自测改名新名\(tag)"
        let newRef = try NoteRelink.renameFromUI(target, to: newName, in: ws, window: x.c.window)
        _ = await x.wait(5) { ws.noteBody(onDisk)?.contains(newName) == true && ed.currentText.contains(newName) }
        x.check(ws.noteBody(onDisk) == "见 [[\(newName)#小节|别名]] 与 [[\(newName)]]",
                "盘上那篇：链接换成新名字，#小节与别名不动（\(ws.noteBody(onDisk) ?? "-")）")
        x.check(ed.currentText == "原来的一行\n刚打的 [[\(newName)]] 还没存", "开着那篇：只在编辑区里的链接也换了、刚打的字还在")
        x.check(ws.noteBody(open) == ed.currentText, "开着那篇改完写了盘，编辑区与盘上一致（之后的自动保存不会盖回旧名字）")
        x.check(cT.tabs.tab.noteRef == newRef && newRef.title == newName, "开着它的标签跟到新名字")
        for r in [newRef, onDisk, open] { if let u = ws.noteURL(r) { try? FileManager.default.trashItem(at: u, resultingItemURL: nil) } }
        ws.refreshNotes()
    }
}
#endif

#if DEBUG
/// 服务器镜像只读（`MARKDOWN-NOTES-PLAN.md §11` 界面，原写「待用户实测」）：引用目录在这台电脑上不在、工作区里有服务器拉下来的
/// `NotesMirror/<源 id>/`：笔记能打开看，编辑区不能改字；改正文 / 新建 / 改名 / 删都被拒；Agent `edit_markdown` 报错。
@MainActor
enum NoteMirrorCases {
    static func mirrorReadOnly(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared, let wsDir = x.ws.folder else { throw SelfTestFailure("没有 AppDelegate / 工作区目录") }
        let ws = x.ws, fm = FileManager.default, tag = String(UUID().uuidString.prefix(4))
        let gone = x.out.appendingPathComponent("data/别的电脑上的目录-\(tag)", isDirectory: true)
        try fm.createDirectory(at: gone, withIntermediateDirectories: true)
        guard let src = ws.addReferencedNotesFolder(gone) else { throw SelfTestFailure("引用不了目录") }
        try fm.removeItem(at: gone)                                         // 这台电脑上没有这个目录
        let mirror = wsDir.appendingPathComponent("NotesMirror/\(src.id)", isDirectory: true)
        try fm.createDirectory(at: mirror, withIntermediateDirectories: true)
        try "服务器上的正文".write(to: mirror.appendingPathComponent("镜像笔记.md"), atomically: true, encoding: .utf8)
        defer { ws.removeReferencedNotesFolder(id: src.id); try? fm.removeItem(at: mirror) }
        ws.refreshNotes()
        let ref = NoteRef(sourceID: src.id, relPath: "镜像笔记.md")
        x.check(ws.isMirrorSource(src.id) && ws.noteBody(ref) == "服务器上的正文", "认出是服务器镜像，笔记读得出")

        func rejected(_ what: String, _ f: () throws -> Void) {
            do { try f(); x.check(false, "\(what)：应该被拒，却做成了") } catch WorkspaceError.readOnlyMirror {
                x.check(true, "\(what)：被拒（只读副本）")
            } catch { x.check(false, "\(what)：报的不是只读（\(error)）") }
        }
        rejected("改正文") { try ws.saveNoteBody(ref, text: "改了") }
        rejected("新建笔记") { _ = try ws.createNote(title: "新的", in: src.id) }
        rejected("改名") { _ = try ws.renameNote(ref, to: "改名") }
        rejected("删除") { try ws.deleteNote(ref) }
        x.check(ws.noteBody(ref) == "服务器上的正文", "镜像里的文件一个字没变")

        let r = try await x.app.mcp.catalog.call(name: "edit_markdown", arguments: [
            "workspace": wsDir.path, "note_ref": ref.key, "old_text": "服务器", "new_text": "本机",
        ], context: MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: true))
        x.check(r["isError"] as? Bool == true && ws.noteBody(ref) == "服务器上的正文", "Agent edit_markdown：报错、文件没变")

        guard let c = delegate.spawnTab(after: x.c.tabs, select: true) else { throw SelfTestFailure("开不了标签") }
        defer { x.dismiss(c); x.c.tabs.focusWindow() }
        c.tabs.tab.openMarkdown(ref)
        var eds: [MarkdownDocView] = []
        _ = await x.wait(3) { eds = c.window.map(MarkdownDocView.selfTestEditors) ?? []; return !eds.isEmpty }
        x.check(eds.first?.currentText == "服务器上的正文" && eds.first?.selfTestEditable == false, "打开能看、编辑区不能改字（可编辑：\(eds.first?.selfTestEditable.description ?? "-")）")
    }
}
#endif

#if DEBUG
/// 笔记新建文件夹的两个边角（`MARKDOWN-NOTES-PLAN.md §13` 107、108，原写「待用户实测」）：
/// 子目录下新建、父目录自动展开、同名再建得「名字 2」（走侧栏问到名字之后那一步 `newNoteFolder`）；
/// 一篇笔记都没有的工作区建了文件夹，侧栏出现「笔记」段。
@MainActor
enum NoteFolderCases {
    static func newNoteFolder(_ x: SelfTestContext) async throws {
        guard let sb = x.c.selfTestSidebar, let builtin = x.ws.noteSource(id: NoteRoot.workspaceID) else { throw SelfTestFailure("侧栏 / 内建笔记源不在") }
        let ws = x.ws, tag = String(UUID().uuidString.prefix(4))
        let parent = try ws.createNoteFolder(named: "自测父目录\(tag)")
        defer { if let root = try? ws.noteRoot(NoteRoot.workspaceID) { try? FileManager.default.trashItem(at: root.appendingPathComponent(parent), resultingItemURL: nil) }; ws.refreshNotes() }
        await x.sleep(0.3)
        let parentID = "§folder:\(NoteRoot.workspaceID):\(parent)"
        x.check(sb.selfTestExpanded(parentID) != true, "前提：父目录收着")
        let a = try sb.newNoteFolder(source: builtin, parent: parent, name: "子目录")
        let b = try sb.newNoteFolder(source: builtin, parent: parent, name: "子目录")
        x.check(a == parent + "/子目录" && b == parent + "/子目录 2", "同名再建：得「子目录 2」（\(a)、\(b)）")
        _ = await x.wait(2) { sb.selfTestExpanded(parentID) == true }
        x.check(sb.selfTestExpanded(parentID) == true, "在子目录下新建：父目录自动展开")
        x.check(sb.selfTestExpanded("§folder:\(NoteRoot.workspaceID):\(b)") != nil, "新目录在侧栏里看得见")

        // 108：空工作区（还没有 Notes/）建文件夹 → 「笔记」段出现
        let pkg = x.out.appendingPathComponent("data/空工作区-\(tag).\(WorkspaceManager.packageExtension)")
        _ = try MCPFacade.shared.createWorkspace(path: pkg.path, activate: false)
        guard let ws2 = WorkspaceRegistry.shared.openManager(at: pkg) else { throw SelfTestFailure("空工作区没开出来") }
        defer { for c in ws2.readers.all { c.window?.close() } }
        let sections0 = SidebarTree.notes(ws2.noteTrees.map { ($0.source, $0.root) })
        x.check(sections0.isEmpty, "前提：空工作区没有「笔记」段")
        _ = try ws2.createNoteFolder(named: "第一个文件夹")
        let sections1 = SidebarTree.notes(ws2.noteTrees.map { ($0.source, $0.root) })
        x.check(sections1.contains { $0.id == "§notes:" + NoteRoot.workspaceID }, "建了文件夹：出现「笔记」段（\(sections1.map(\.id))）")
    }
}
#endif

#if DEBUG
/// 引用目录的多条路径（`MARKDOWN-NOTES-PLAN.md §10` ①~③，原写「待用户实测」）：引用目录只记着别台电脑上的路径时段名注明「不在这台电脑上」、
/// 右键有「添加这台电脑上的位置…」；加上本机路径后段名不再注明、笔记能打开、「位置」子菜单列出两条；加重了 / 被别的源用了 / 在工作区里各回各的结果；
/// 移除路径至少留一条。
@MainActor
enum NoteLocationCases {
    static func noteLocations(_ x: SelfTestContext) async throws {
        guard let sb = x.c.selfTestSidebar, let wsDir = x.ws.folder else { throw SelfTestFailure("侧栏 / 工作区目录不在") }
        let ws = x.ws, fm = FileManager.default, tag = String(UUID().uuidString.prefix(4))
        let base = x.out.appendingPathComponent("data/多路径-\(tag)", isDirectory: true)
        let there = base.appendingPathComponent("别的电脑上", isDirectory: true), here = base.appendingPathComponent("这台电脑上", isDirectory: true)
        let other = base.appendingPathComponent("别的引用", isDirectory: true)
        for d in [there, here, other] { try fm.createDirectory(at: d, withIntermediateDirectories: true) }
        try "这台电脑上的正文".write(to: here.appendingPathComponent("甲.md"), atomically: true, encoding: .utf8)
        guard let src = ws.addReferencedNotesFolder(there), let otherSrc = ws.addReferencedNotesFolder(other) else { throw SelfTestFailure("引用不了目录") }
        defer { ws.removeReferencedNotesFolder(id: src.id); ws.removeReferencedNotesFolder(id: otherSrc.id) }
        try fm.removeItem(at: there)                                   // 只记着别台电脑上的路径
        ws.refreshNotes()
        func source() -> NoteRoot? { ws.noteSource(id: src.id) }
        x.check(source().map(sb.noteSectionTitle) == String(format: L("%@ ↗ (not on this Mac)"), src.name),
                "只有别台电脑的路径：段名注明不在这台电脑上（\(source().map(sb.noteSectionTitle) ?? "-")）")
        await x.sleep(0.3)
        let menu0 = sb.selfTestMenuTitles { $0 == "§notes:" + src.id } ?? []
        x.check(menu0.contains(L("Add Location on This Mac…")), "段头右键有「添加这台电脑上的位置…」")

        // ①：加本机路径 → 排最前、用它；②：段名不再注明、笔记能打开
        let r = ws.addReferencedNotesLocation(id: src.id, url: here)
        x.check({ if case .added = r { return true }; return false }() && source()?.paths.first == here.standardizedFileURL.path
                && source()?.localPath() == here.standardizedFileURL.path, "加这台电脑上的位置：排在最前、本机用它")
        x.check(source().map(sb.noteSectionTitle) == "\(src.name) \u{2197}", "段名不再注明（\(source().map(sb.noteSectionTitle) ?? "-")）")
        x.check(ws.noteBody(NoteRef(sourceID: src.id, relPath: "甲.md")) == "这台电脑上的正文", "笔记能打开")
        func kind(_ r: WorkspaceManager.AddLocationResult) -> String {
            switch r { case .added: return "added"; case .alreadyThere: return "already"; case .insideWorkspace: return "inside"; case .usedByOther: return "other" }
        }
        x.check(kind(ws.addReferencedNotesLocation(id: src.id, url: here)) == "already", "同一条再加：已经有了")
        x.check(kind(ws.addReferencedNotesLocation(id: src.id, url: other)) == "other", "别的引用目录在用的路径：不让加")
        x.check(kind(ws.addReferencedNotesLocation(id: src.id, url: wsDir.appendingPathComponent("Notes"))) == "inside", "工作区里的路径：不让加")

        // ③：「位置」子菜单列两条；移除到只剩一条后不再让删
        await x.sleep(0.3)
        let menu1 = sb.selfTestMenuTitles { $0 == "§notes:" + src.id } ?? []
        let locs = menu1.filter { $0.hasPrefix(L("Locations") + " › ") && $0.components(separatedBy: " › ").count == 2 }
        x.check(locs.count == 2, "「位置」子菜单列出两条路径（\(locs)）")
        ws.removeReferencedNotesLocation(id: src.id, path: there.standardizedFileURL.path)
        x.check(source()?.paths == [here.standardizedFileURL.path], "移除别台电脑那条：只剩本机这条")
        ws.removeReferencedNotesLocation(id: src.id, path: here.standardizedFileURL.path)
        x.check(source()?.paths.count == 1, "只剩一条时不让移除")
    }
}
#endif
