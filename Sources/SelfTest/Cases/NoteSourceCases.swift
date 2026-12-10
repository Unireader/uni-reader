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
