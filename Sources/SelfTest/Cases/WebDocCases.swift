#if DEBUG
import AppKit
import UniCore

/// 网页课件的数据接线（`WEB-DOC-PLAN.md §8.1` 第 4、5、7 条，原写「待用户实测」；分拣见 `records/MANUAL-CHECKS-TRIAGE.md`）：
/// 页面里 `unireader.set` 写进库、关了再开 `get` 读得回；改名 / 换首页 / 从文件夹重新导入之后数据还在；
/// Agent 改开着的课件，标签当场重新载入新内容；Agent 写的数据页面里读得到。另一个用例 `webDocShow` 测显示与接线。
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

    /// 网页课件的显示与几条接线（`WEB-DOC-PLAN.md §8.1` 第 1、2、3、8（Mac）条，原写「待用户实测」）：
    /// 带图片 / 样式表的课件内嵌显示正常；内嵌按 Range 取一段字节回 206；本机浏览器服务子页面与相对资源都取得到、也认 Range；
    /// 子页面关标签再开停在子页且后退灰，「回到首页」回首页、后退回子页，在首页时首页键灰。
    static func webDocShow(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let ws = x.ws
        let png: Data = {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4,
                                       hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            return rep.representation(using: .png, properties: [:])!
        }()
        let blob = Data((0..<200).map { UInt8($0) })
        let files: [String: Data] = [
            "index.html": Data("<link rel=stylesheet href='css/s.css'><p id=t>首页</p><img id=i src='img/a.png'><a id=go href='sub/b.html'>下一页</a>".utf8),
            "css/s.css": Data("#t { color: rgb(1, 2, 3); }".utf8),
            "img/a.png": png,
            "sub/b.html": Data("<p id=t>子页</p><img id=i src='../img/a.png'>".utf8),
            "v.bin": blob,
        ]
        let w = try ws.createWebDoc(title: "自测-网页显示", files: files, entry: "index.html")
        var opened: [ReaderWindowController] = []
        defer { for c in opened where c !== x.c { x.dismiss(c) }; x.c.tabs.focusWindow(); try? ws.trashWebDoc(id: w.id) }
        func poll(_ seconds: Double, _ ok: () async -> Bool) async -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end { if await ok() { return true }; await x.sleep(0.1) }
            return await ok()
        }
        func show() async throws -> WebDocView? {
            let (c, _) = try delegate.showWebPage(w.id, path: nil, in: ws, activate: false)
            if !opened.contains(where: { $0 === c }) { opened.append(c) }
            var v: WebDocView?
            _ = await x.wait(4) { v = c.selfTestPage as? WebDocView; return v?.selfTestURLPath != nil }
            _ = await poll(4) { await v?.selfTestRun("return typeof unireader + document.readyState") as? String == "objectcomplete" }
            return v
        }
        guard let v = try await show() else { throw SelfTestFailure("网页标签没出来") }

        // 第 1 条：图片、样式表都载上了
        let img = await v.selfTestRun("const i = document.getElementById('i'); await i.decode().catch(() => {}); return i.naturalWidth") as? Int
        let color = await v.selfTestRun("return getComputedStyle(document.getElementById('t')).color") as? String
        x.check(img == 16 && color == "rgb(1, 2, 3)", "内嵌显示：图片载上（宽 \(img.map(String.init) ?? "-")）、样式表生效（\(color ?? "-")）")

        // 第 2 条：内嵌按 Range 取
        let range = await v.selfTestRun("""
            const r = await fetch('v.bin', {headers: {Range: 'bytes=10-19'}});
            const b = new Uint8Array(await r.arrayBuffer());
            return r.status + '|' + r.headers.get('Content-Range') + '|' + Array.from(b).join(',')
            """) as? String
        x.check(range == "206|bytes 10-19/200|10,11,12,13,14,15,16,17,18,19", "内嵌按 Range 取：206、Content-Range 对、字节对（\(range ?? "-")）")

        // 第 3 条：本机浏览器服务（不拉起浏览器，只取地址后自己请求）
        let base: URL = try await withCheckedThrowingContinuation { cont in
            do { try WebDocLocalServer.shared.address(webId: w.id, workspace: ws, path: "sub/b.html") { cont.resume(with: $0) } }
            catch { cont.resume(throwing: error) }
        }
        let (subData, subResp) = try await URLSession.shared.data(from: base)
        let imgURL = URL(string: "../img/a.png", relativeTo: base)!.absoluteURL
        let (imgData, imgResp) = try await URLSession.shared.data(from: imgURL)
        x.check((subResp as? HTTPURLResponse)?.statusCode == 200 && String(decoding: subData, as: UTF8.self).contains("子页")
                && (imgResp as? HTTPURLResponse)?.statusCode == 200 && imgData == png,
                "浏览器服务：子页面与它的相对路径资源都取得到")
        var rq = URLRequest(url: URL(string: "../v.bin", relativeTo: base)!.absoluteURL)
        rq.setValue("bytes=190-", forHTTPHeaderField: "Range")
        let (part, partResp) = try await URLSession.shared.data(for: rq)
        x.check((partResp as? HTTPURLResponse)?.statusCode == 206 && part == blob.suffix(10), "浏览器服务也认 Range（206、末尾 10 字节）")

        // 第 8 条（Mac）：在首页时首页键灰；点链接去子页 → 关标签再开停在子页、后退灰；回到首页 → 首页、后退回子页
        x.check(!v.selfTestHomeEnabled, "在首页：首页键灰")
        _ = await v.selfTestRun("document.getElementById('go').click(); return 1")
        _ = await x.wait(3) { v.selfTestURLPath == "/sub/b.html" }
        _ = await x.wait(2) { v.selfTestHomeEnabled }
        x.check(v.selfTestURLPath == "/sub/b.html" && v.selfTestHomeEnabled, "点链接到子页：首页键能点")
        for c in opened where c !== x.c { x.dismiss(c) }
        opened.removeAll()
        await x.sleep(0.4)
        guard let v2 = try await show() else { throw SelfTestFailure("重开网页标签没出来") }
        _ = await x.wait(3) { v2.selfTestURLPath == "/sub/b.html" }
        x.check(v2.selfTestURLPath == "/sub/b.html" && !v2.canGoBack, "关标签再开：停在子页、后退灰（\(v2.selfTestURLPath ?? "-")）")
        v2.selfTestGoHome()
        _ = await x.wait(3) { v2.selfTestURLPath == "/index.html" }
        _ = await x.wait(2) { !v2.selfTestHomeEnabled }
        _ = await x.wait(3) { v2.canGoBack }
        x.check(v2.selfTestURLPath == "/index.html" && v2.canGoBack && !v2.selfTestHomeEnabled, "回到首页：到了首页、首页键灰、能后退（\(v2.selfTestURLPath ?? "-")，首页键 \(v2.selfTestHomeEnabled)，后退 \(v2.canGoBack)）")
        _ = v2.navigateHistory(back: true)
        _ = await x.wait(3) { v2.selfTestURLPath == "/sub/b.html" }
        x.check(v2.selfTestURLPath == "/sub/b.html", "后退：回到子页")
    }
}
#endif
