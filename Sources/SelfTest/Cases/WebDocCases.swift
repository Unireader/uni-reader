#if DEBUG
import AppKit
import UniCore

/// 网页课件的数据接线（`WEB-DOC-PLAN.md §8.1` 第 4、5、7 条，原写「待用户实测」；分拣见 `records/MANUAL-CHECKS-TRIAGE.md`）：
/// 页面里 `unireader.set` 写进库、关了再开 `get` 读得回；改名 / 换首页 / 从文件夹重新导入之后数据还在；
/// Agent 改开着的课件，标签当场重新载入新内容；Agent 写的数据页面里读得到。
@MainActor
enum WebDocCases {
    static func webDocData(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared, let store = x.ws.store else { throw SelfTestFailure("没有 AppDelegate / 库") }
        /// 页面里的状态要跑 JS 才问得到（异步），`x.wait` 只收同步条件：这里自己轮询
        func poll(_ seconds: Double, _ ok: () async -> Bool) async -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end { if await ok() { return true }; await x.sleep(0.1) }
            return await ok()
        }
        let ws = x.ws
        let pages = ["index.html": Data("<p id=t>第一版</p>".utf8), "b.html": Data("<p id=t>第二页</p>".utf8)]
        let w = try ws.createWebDoc(title: "自测-网页数据", files: pages, entry: "index.html")
        var opened: [ReaderWindowController] = []
        defer { for c in opened where c !== x.c { x.dismiss(c) }; x.c.tabs.focusWindow(); try? ws.trashWebDoc(id: w.id) }
        func show() async throws -> WebDocView? {
            let (c, _) = try delegate.showWebPage(w.id, path: nil, in: ws, activate: false)
            if !opened.contains(where: { $0 === c }) { opened.append(c) }
            var v: WebDocView?
            _ = await x.wait(4) {
                v = c.selfTestPage as? WebDocView
                return v?.selfTestURLPath != nil
            }
            // 先载入的可能还是空白页：等到页面的桥接对象出来、文档载完
            _ = await poll(4) { await v?.selfTestRun("return typeof unireader + document.readyState") as? String == "objectcomplete" }
            return v
        }
        guard let v = try await show() else { throw SelfTestFailure("网页标签没出来") }

        // 第 4 条：页面里 set → 库里有；关掉再开 get 读得回
        let setResult = await v.selfTestRun("try { await unireader.set('进度', {chapter: 3, done: true}); return 'ok' } catch (e) { return 'err ' + e }") as? String
        x.check(setResult == "ok", "页面里 unireader.set 没报错（\(setResult ?? "nil")）")
        let stored = try store.webKVValue(webId: w.id, key: "进度")
        x.check(stored?.contains("\"chapter\":3") == true, "页面里 unireader.set：写进了库（\(stored ?? "无")）")
        for c in opened where c !== x.c { x.dismiss(c) }
        opened.removeAll()
        await x.sleep(0.3)
        guard let v2 = try await show() else { throw SelfTestFailure("重开网页标签没出来") }
        let back = await v2.selfTestRun("const v = await unireader.get('进度'); return v && v.chapter") as? Int
        x.check(back == 3, "关了再开：unireader.get 读得回（\(back.map(String.init) ?? "无")）")

        // 第 5 条：改名 / 换首页 / 从文件夹重新导入，数据都在
        ws.renameWebDoc(id: w.id, title: "自测-网页数据-改名")
        ws.setWebDocEntry(id: w.id, entry: "b.html")
        let folder = x.out.appendingPathComponent("data/网页重导-\(UUID().uuidString.prefix(4))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("<p id=t>重新导入</p>".utf8).write(to: folder.appendingPathComponent("index.html"))
        let re = try await ws.importWebFolder(folder, replacing: w.id)
        x.check(re.id == w.id && ws.webDoc(id: w.id)?.title.isEmpty == false, "从文件夹重新导入：还是同一份（id 不变）")
        let kept = try store.webKVValue(webId: w.id, key: "进度")
        x.check(stored != nil && kept == stored, "改名、换首页、重新导入之后：页面存的数据还在")

        // 第 7 条：Agent 改开着的课件 → 标签当场载入新内容；Agent 写数据 → 页面读得到
        let ctx = MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: true)
        _ = try await x.app.mcp.catalog.call(name: "update_web_page", arguments: [
            "web_id": w.id, "files": [["path": "index.html", "content": "<p id=t>Agent 改过</p>"]], "start_page": "index.html",
        ], context: ctx)
        let changed = await poll(4) { await v2.selfTestRun("return document.getElementById('t')?.textContent") as? String == "Agent 改过" }
        x.check(changed, "Agent 改了开着的课件：标签当场载入新内容")
        _ = try await x.app.mcp.catalog.call(name: "write_web_page_data", arguments: ["web_id": w.id, "set": ["分数": 95]], context: ctx)
        let score = await v2.selfTestRun("return await unireader.get('分数')") as? Int
        x.check(score == 95 && (try? store.webKVValue(webId: w.id, key: "分数")) == "95", "Agent 写的数据：库里有、页面里读得到（\(score.map(String.init) ?? "无")）")
    }
}
#endif
