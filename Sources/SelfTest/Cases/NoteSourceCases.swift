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
