#if DEBUG
import UIKit
import UniCore
import UniStore

/// 第一次打开 App 时装的示例工作区（`docs/STARTER-WORKSPACE.md`）：只装一次；书、笔记、画板都在、都打得开。
extension SelfTest {
    func starter() async throws {
        let suite = "selftest.starter", registry = WorkspaceRegistry.shared
        guard let defaults = UserDefaults(suiteName: suite) else { return }
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        registry.reload()
        guard registry.recents.isEmpty else {   // 真机上有用户自己的工作区：正好核对「有工作区就不装」
            check(registry.installStarterOnFirstLaunch(defaults: defaults) == nil, "已经有工作区：不装示例")
            return
        }
        guard let got = registry.installStarterOnFirstLaunch(defaults: defaults) else { throw Stop(description: "示例工作区没装成") }
        defer {
            try? FileManager.default.removeItem(at: got.folder)
            registry.reload()
        }
        check(registry.recents.map(\.name) == [L("Sample Workspace")], "首页列出示例工作区", "\(registry.recents.map(\.name))")
        await router.open(starter: got)
        guard let split = router.current else { throw Stop(description: "示例工作区没打开") }
        let ws = split.workspace
        check(ws.documents.count == 1 && ws.allNotes.count == 3 && ws.boards.count == 1, "一本书、三篇笔记、一张画板",
              "\(ws.documents.count) \(ws.allNotes.count) \(ws.boards.count)")
        if UIDevice.current.userInterfaceIdiom == .phone { split.open(documentId: got.documentId) }
        guard await wait(8, { split.reader?.reader?.didSetup == true }), let vc = split.reader, let r = vc.reader else { throw Stop(description: "使用指南没打开") }
        let s = vc.session
        check(await wait { s.highlights.count == 1 && s.textNotes.count == 1 && s.bookmarks.count == 1 && s.strokes.count == 5 }, "书页上现成的标注都在",
              "\(s.highlights.count) \(s.textNotes.count) \(s.bookmarks.count) \(s.strokes.count)")
        for page in 0..<6 {
            s.jump(page: page, frac: 0, kind: .list)
            _ = await wait { s.currentPageIndex == page && !r.follower.isActive }
            await pause(0.6)
            shot("20-指南-\(page + 1)")
        }
        split.open(note: got.note, push: false)
        check(await wait { (split.detailTop as? MarkdownNoteViewController)?.isViewLoaded == true }, "清单那篇笔记打得开")
        await pause(0.6)
        shot("21-清单")
        for n in ws.allNotes where n.ref != got.note {
            split.open(note: n.ref, push: false)
            await pause(0.8)
            shot("21-\(n.ref.title)")
        }
        split.open(board: ws.boards[0].id)
        check(await wait(5) { split.board?.canvas.didPlace == true && (split.board?.session.scratchStrokes.count ?? 0) > 40 }, "画板打得开、笔迹都在")
        await pause(0.6)
        shot("22-画板")
        router.showLauncher()
        await pause(0.3)
        check(registry.installStarterOnFirstLaunch(defaults: defaults) == nil, "只装一次")
    }
}
#endif
