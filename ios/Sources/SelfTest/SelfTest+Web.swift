#if DEBUG
import UIKit
import UniCore
import UniStore
import WebKit

/// 网页课件：显示（子目录里的脚本与图）、存进度、别处改了通知页面、记住看到哪、弹窗、App 内链接、缺文件的提示、导入文件夹、删除。
extension SelfTest {
    func webPages(_ split: WorkspaceSplitController, doc: String) async throws {
        let ws = split.workspace
        let png = UIGraphicsImageRenderer(size: .init(width: 20, height: 20)).pngData { UIColor.systemRed.setFill(); $0.fill(.init(x: 0, y: 0, width: 20, height: 20)) }
        let index = """
        <!doctype html><html><head><meta name="viewport" content="width=device-width"><title>样例课件</title><script src="js/app.js"></script></head>
        <body><h1>第一课</h1><p>找得到的字</p><img id="pic" src="img/a.png" width="120"><p><a id="next" href="chapter/one.html">下一章</a></p><div style="height:4000px"></div>到底</body></html>
        """
        let files = ["index.html": Data(index.utf8), "js/app.js": Data("window.loaded = 1; window.changes = 0; addEventListener('unireader:change', () => changes++);".utf8), "img/a.png": png,
                     "chapter/one.html": Data("<title>第二课</title><h1>第二课</h1>".utf8)]
        let w = try ws.createWebDoc(title: "样例", files: files, entry: nil)
        split.open(web: w.id)
        guard await wait(8, { (split.detailTop as? WebDocViewController)?.web.title == "样例课件" }), let vc = split.detailTop as? WebDocViewController else {
            throw Stop(description: "网页没打开")
        }
        func js(_ body: String) async -> Any? { try? await vc.web.callAsyncJavaScript(body, arguments: [:], in: nil, contentWorld: .page) }
        check(await wait { vc.title == "样例课件" && !vc.homeItem.isEnabled }, "标题用页面的，眼下就在首页")
        let width = await js("await document.getElementById('pic').decode(); return document.getElementById('pic').naturalWidth * window.loaded") as? Int
        check((width ?? 0) > 0, "子目录里的脚本和图都取到了", "\(width ?? -1)")
        await pause(0.3)
        shot("15-网页")

        func run(_ v: WebDocViewController, _ code: String) { v.web.evaluateJavaScript(code, completionHandler: nil) }   // 不等结果

        // 存进度
        let back = await js("await unireader.set('p', { n: 3 }); return (await unireader.get('p')).n + (await unireader.get('没有', 10))") as? Int
        check(back == 13, "页面存、取自己的数据", "\(back ?? -1)")
        check((try? ws.store?.webKVValue(webId: w.id, key: "p")) == "{\"n\":3}", "落在工作区里")
        ws.webKVChangedRemotely()
        await pause(0.3)
        let changes = await js("return window.changes") as? Int
        check(changes == 1, "别处改了：页面收到通知", "\(changes ?? -1)")

        // 记住滚到哪（重新载入回原处）、看到哪一页（重新打开还在那一页）
        func y() -> CGFloat { vc.web.scrollView.contentOffset.y + vc.web.scrollView.adjustedContentInset.top }
        vc.web.scrollView.setContentOffset(CGPoint(x: 0, y: 1200 - vc.web.scrollView.adjustedContentInset.top), animated: false)
        await pause(0.8)
        vc.web.reload()
        await pause(0.4)
        check(await wait(6) { !vc.web.isLoading && abs(y() - 1200) < 4 }, "重新载入：回到原来滚到的地方", "\(y())")
        _ = await js("document.getElementById('next').click()")
        check(await wait { vc.title == "第二课" && vc.homeItem.isEnabled && vc.web.canGoBack }, "点到下一章")
        split.openSchedule()
        split.open(web: w.id)
        guard await wait(8, { (split.detailTop as? WebDocViewController)?.web.title == "第二课" }), let again = split.detailTop as? WebDocViewController else {
            check(false, "重新打开：还在上次那一页"); return
        }
        check(true, "重新打开：还在上次那一页")
        again.goHome()
        check(await wait { again.web.title == "样例课件" }, "回到首页")

        // 弹窗：点了有回音；弹着时界面被换掉也不出事
        run(again, "window.answer = confirm('继续吗') ? 1 : 2")
        check(await wait { again.presentedViewController is UIAlertController }, "页面的确认框弹出来")
        again.presentedViewController?.dismiss(animated: false)
        await pause(0.5)
        let answer = try? await again.web.evaluateJavaScript("window.answer") as? Int
        check(answer == 2, "没点按钮就收起：按取消答", "\(answer ?? -1)")

        // 指向书的链接在 App 里开
        run(again, "location.href = 'unireader://open?doc=\(doc)&page=5'")
        check(await wait(8) { split.reader?.docTab.docID == doc }, "页面里指向书的链接：打开那本书")

        // 缺文件；导入一个文件夹；删除
        let one = w.entries.first { $0.p == "img/a.png" }!
        if let folder = ws.folder { try? FileManager.default.removeItem(at: WebAssets.url(in: folder, sha256: one.h)) }
        check(ws.webDocFilesMissing(w) == 1, "知道缺了一个文件")
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("web-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        for (p, d) in files {
            let u = tmp.appendingPathComponent(p)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try d.write(to: u)
        }
        let made = try await ws.importWebFolder(tmp)
        check(made.title == "样例课件" && made.entries.count == 4 && ws.webDocFilesMissing(made) == 0, "导入一个文件夹", "\(made.title)，\(made.entries.count) 个文件")
        split.open(web: made.id)
        guard await wait(8, { (split.detailTop as? WebDocViewController)?.web.title == "样例课件" }), let last = split.detailTop as? WebDocViewController else { check(false, "打开导入的"); return }
        try ws.trashWebDoc(id: made.id)
        check(await wait { last.contentUnavailableConfiguration != nil }, "开着时被删掉：说一声")
        try ws.trashWebDoc(id: w.id)
        check(ws.webDocs.isEmpty && WebDocPage.lastPath(webId: w.id) == nil, "删干净，本机记着的位置也清掉")

        // 最近删除：网页放得回来；删掉的笔记也放得回来，撞名就加编号
        let ref = try ws.createNote(named: "要删的笔记", text: "正文", in: NoteRoot.workspaceID, folder: "")
        try ws.deleteNote(ref)
        _ = try ws.createNote(named: "要删的笔记", text: "新的", in: NoteRoot.workspaceID, folder: "")
        let bin = TrashViewController(workspace: ws)
        split.present(UINavigationController(rootViewController: bin), animated: false)
        guard await wait(4, { bin.view.window != nil }) else { check(false, "最近删除打开"); return }
        let row = bin.entries.firstIndex { $0.manifest.kind == .webDoc && $0.manifest.title == "样例" }
        check(row != nil && bin.notes.contains { $0.title == "要删的笔记" }, "删掉的网页和笔记都列着", "\(bin.entries.map(\.listTitle))，\(bin.notes.map(\.title))")
        await pause(0.4)
        shot("17-最近删除")
        if let row { bin.putBack(at: IndexPath(row: row, section: 0)) }
        check(ws.webDocs.map(\.title) == ["样例"], "网页放回来了")
        if let i = bin.notes.firstIndex(where: { $0.title == "要删的笔记" }) { bin.putBack(at: IndexPath(row: i, section: 1)) }
        let names = ws.allNotes.map(\.title)
        check(names.contains("要删的笔记") && names.contains("要删的笔记 2"), "笔记放回来了，撞名加编号", "\(names)")
        bin.dismiss(animated: false)
        _ = await wait { split.presentedViewController == nil }
    }
}
#endif
