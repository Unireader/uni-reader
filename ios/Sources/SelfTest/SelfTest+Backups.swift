#if DEBUG
import UIKit
import UniCore

/// 备份：退到后台自动做一份、手动做一份、还原。还原会重开工作区，所以排在这一份自测的最后。
extension SelfTest {
    func backups(_ split: WorkspaceSplitController, doc: String) async throws {
        let ws = split.workspace
        guard let folder = ws.folder, let scene = split.view.window?.windowScene else { return }
        func items() -> [BackupService.Item] { BackupService.items(in: folder) }
        for i in items() { try FileManager.default.removeItem(at: i.url) }
        scene.delegate?.sceneDidEnterBackground?(scene)
        check(await wait(10) { items().count == 1 }, "退到后台：自动备份一份", "\(items().count) 份")

        // 书开着、刚写的还没落库就点「立即备份」：备份里要有
        split.open(documentId: doc)
        guard await wait(8, { split.reader?.reader?.didSetup == true }), let s = split.reader?.session else { throw Stop(description: "阅读区没落位") }
        _ = s.addBookmark(page: 4, frac: 0, title: "备份前加的")
        let list = BackupsViewController(workspace: ws) { split.restore($0) }
        split.present(UINavigationController(rootViewController: list), animated: false)
        await pause(1.1)   // 文件名精确到秒：别和上一份撞名
        list.backUp()
        check(await wait(10) { list.items.count == 2 }, "立即备份：列表里多一份", "\(list.items.count) 份")
        await pause(0.4)
        shot("25-备份")
        guard let made = list.items.first else { return }
        split.dismiss(animated: false)

        _ = s.addBookmark(page: 5, frac: 0, title: "备份后加的")
        ws.rename(documentId: doc, title: "改过名的书")
        await pause(0.3)
        split.restore(made)
        check(await wait(10) { self.router.current != nil && self.router.current !== split && self.router.current?.workspace.store != nil }, "还原：工作区自己重新打开")
        guard let now = router.current else { return }
        check(ws.store == nil && now.workspace.document(id: doc)?.title == "样书", "书名退回备份时的", now.workspace.document(id: doc)?.title ?? "没有这本书")
        now.open(documentId: doc)
        _ = await wait(8) { now.reader?.reader?.didSetup == true }
        let marks = now.reader?.session.bookmarks.map(\.title) ?? []
        check(marks == ["备份前加的"], "备份前的在、备份后的没了", marks.joined(separator: "、"))
        check(items().contains { $0.isRestorePoint }, "还原前的那份留成还原点")
        _ = now.reader?.session.addBookmark(page: 6, frac: 0, title: "还原后加的")
        now.reader?.settle()
        now.reader?.close()
        now.open(documentId: doc)
        check(await wait(8) { now.reader?.session.bookmarks.count == 2 }, "还原后接着写，存得进去", "\(now.reader?.session.bookmarks.count ?? -1) 个书签")
    }
}
#endif
