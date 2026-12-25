#if DEBUG
import AppKit
import UniCore

/// 第一次打开 App 时装的示例工作区（`docs/STARTER-WORKSPACE.md`）。「是不是第一次打开」要看全新的偏好设置，自测里没法重来，
/// 这里走后面那一段：从 App 包里装一份、照预设的标签开窗、东西都在。
@MainActor
enum StarterCases {
    static func starter(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared, let seed = StarterWorkspace.seed() else { throw SelfTestFailure("App 包里没有示例工作区") }
        let dir = x.out.appendingPathComponent("data/示例-\(UUID().uuidString.prefix(4))", isDirectory: true)
        let got = try WorkspaceRegistry.installStarter(seed, in: dir)
        let before = Set(delegate.readerWindowControllers.map { ObjectIdentifier($0) })
        func opened() -> [ReaderWindowController] { delegate.readerWindowControllers.filter { !before.contains(ObjectIdentifier($0)) } }
        defer {
            for c in opened() { x.dismiss(c) }
            WorkspaceRegistry.shared.removeRecent(got.folder)
            x.c.tabs.focusWindow()
        }
        let c = try delegate.makeReaderWindow(workspacePath: got.folder.path, docId: nil, activate: false)
        c.window?.setFrame(x.homeFrame, display: true)
        x.check(await x.wait(5) { opened().count == 2 }, "开出两个标签（实际 \(opened().count)）")
        x.check(c.tabs.tab.content == .pdf(documentID: got.documentId), "停在使用指南（实际 \(TabContent.kind(of: c.tabs.tab.content))）")
        x.check(opened().contains { $0.tabs.tab.content == .markdown(got.note) }, "另一个标签是清单那篇笔记")
        let ws = c.workspace, s = c.tabs.tab.session
        x.check(ws.name == L("Sample Workspace") && ws.documents.count == 1 && ws.allNotes.count == 3 && ws.boards.count == 1,
                "「\(ws.name)」：\(ws.documents.count) 本书、\(ws.allNotes.count) 篇笔记、\(ws.boards.count) 张画板（应为 1 / 3 / 1）")
        x.check(await x.wait(8) { s.pdf?.pageCount == 6 && s.strokes.count == 5 }, "使用指南打得开（\(s.pdf?.pageCount ?? 0) 页，\(s.strokes.count) 笔手写，应为 6 / 5）")
        x.check(s.highlights.count == 1 && s.textNotes.count == 1 && s.bookmarks.count == 1,
                "现成的标注都在（高亮 \(s.highlights.count)、批注 \(s.textNotes.count)、书签 \(s.bookmarks.count)）")
        x.check(s.toc.count >= 6, "有目录（\(s.toc.count) 项）")
        // 笔记里指向书和笔记的链接都认得出
        let broken = ws.allNotes.flatMap { n in
            ((try? String(contentsOf: ws.noteURL(n.ref) ?? got.folder, encoding: .utf8)) ?? "").matches(of: #/\[\[([^\]\#|]+)/#).map { String($0.1) }
        }.filter { name in !ws.documents.contains { $0.title == name } && !ws.allNotes.contains { $0.ref.title == name } }
        x.check(broken.isEmpty, "笔记里没有断链（\(broken)）")
    }
}
#endif
