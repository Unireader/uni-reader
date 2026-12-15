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

    /// 网页里查找（2026-12-15 用户要）与按锚点打开（MCP `open_web_page` 的 `anchor` / `路径#锚点`）。
    /// 查找：⌘F 那条路（`beginReaderSearch`）出系统查找栏，输入后下一处 / 上一处选中页面里的命中，收起后栏拆掉；⌥⌘F 在网页里灰着。
    /// 锚点：标签没开时带锚点 → 停在锚点上；开着时换一页的锚点 / 同一页换锚点都当场过去；
    /// 带锚点重开时不被「记下的滚动位置」拽回去；源码里没有的锚点结果里说一声。
    static func webDocFindAnchor(_ x: SelfTestContext) async throws {
        guard AppDelegate.shared != nil else { throw SelfTestFailure("没有 AppDelegate") }
        let ws = x.ws
        let tall = "<div style='height:2400px'>空白</div>"
        let files: [String: Data] = [
            "index.html": Data("""
                <h1 id=s1>第一节</h1><p>这里有 <b id=m1>独角兽</b> 一只</p>\(tall)
                <h2 id=s2>第二节</h2><p>又一只 <b id=m2>独角兽</b></p>\(tall)
                <h2 id=s3>第三节</h2>\(tall)
                """.utf8),
            "b.html": Data("<h1>第二页</h1>\(tall)<h2 id=end>末尾</h2>\(tall)".utf8),
        ]
        let w = try ws.createWebDoc(title: "自测-网页查找锚点", files: files, entry: "index.html")
        var opened: [ReaderWindowController] = []
        defer { for c in opened where c !== x.c { x.dismiss(c) }; x.c.tabs.focusWindow(); try? ws.trashWebDoc(id: w.id) }
        func poll(_ seconds: Double, _ ok: () async -> Bool) async -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end { if await ok() { return true }; await x.sleep(0.1) }
            return await ok()
        }
        let ctx = MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: true)
        func open(_ args: [String: Any]) async throws -> [String: Any] {
            var a = args
            a["web_id"] = w.id
            a["activate"] = false
            let r = try await x.app.mcp.catalog.call(name: "open_web_page", arguments: a, context: ctx)
            return r["structuredContent"] as? [String: Any] ?? [:]
        }
        /// 眼下的网页视图（MCP 打开后标签在哪扇窗口里，按网页 id 找）。
        func view() -> WebDocView? {
            for c in AppDelegate.shared?.readerWindowControllers ?? [] {
                if let v = c.selfTestPage as? WebDocView, v.webId == w.id {
                    if c !== x.c, !opened.contains(where: { $0 === c }) { opened.append(c) }
                    return v
                }
            }
            return nil
        }
        /// 元素的上沿在不在视口上半截（滚到它了）。
        func near(_ v: WebDocView, _ id: String) async -> Bool {
            await v.selfTestRun("""
                const e = document.getElementById('\(id)'); if (!e) return false;
                const t = e.getBoundingClientRect().top; return t > -5 && t < innerHeight / 2
                """) as? Bool == true
        }

        // ① 标签没开：带「路径#锚点」打开 → 那一页、停在锚点上
        let r1 = try await open(["path": "b.html#end"])
        x.check(r1["path"] as? String == "b.html" && r1["anchor"] as? String == "end" && r1["anchor_in_source"] as? Bool == true,
                "MCP 路径#锚点：拆成页面与锚点、源码里认得出（\(r1)）")
        _ = await x.wait(4) { view()?.selfTestURLPath == "/b.html" }
        guard let v = view() else { throw SelfTestFailure("网页标签没出来") }
        var ok = await poll(4) { await near(v, "end") }
        x.check(v.selfTestURLPath == "/b.html" && ok, "没开时带锚点：到了 b.html、停在 #end")

        // ② 开着时只给锚点 = 首页里的锚点；同一页再换锚点也当场过去
        _ = try await open(["anchor": "#s2"])
        ok = await poll(4) { await near(v, "s2") }
        x.check(v.selfTestURLPath == "/index.html" && ok, "开着时只给锚点：去首页、停在 #s2（\(v.selfTestURLPath ?? "-")）")
        _ = try await open(["path": "index.html", "anchor": "s3"])
        ok = await poll(4) { await near(v, "s3") }
        x.check(ok, "同一页换锚点：停在 #s3")
        let r4 = try await open(["anchor": "没有这个"])
        x.check(r4["anchor_in_source"] as? Bool == false, "源码里没有的锚点：结果里 anchor_in_source = false")

        // ③ 查找：⌘F 出系统查找栏，输入后下一处 / 上一处选中命中
        guard let c = opened.first(where: { ($0.selfTestPage as? WebDocView) === v }) ?? (x.c.selfTestPage === v ? x.c : nil)
        else { throw SelfTestFailure("找不到装网页的窗口") }
        _ = try await open(["anchor": "s1"])
        _ = await poll(4) { await near(v, "s1") }
        // 系统查找栏会把搜索词写进全系统共用的「查找剪贴板」：测完放回用户原来的
        let findPB = NSPasteboard(name: .find)
        let userFind = findPB.string(forType: .string)
        defer { if let userFind { findPB.clearContents(); findPB.setString(userFind, forType: .string) } }
        c.beginReaderSearch(nil)
        _ = await x.wait(2) { v.selfTestFindBarShown }
        x.check(v.selfTestFindBarShown, "⌘F：网页里出了查找栏")
        guard let field = v.selfTestFindField else { throw SelfTestFailure("查找栏里没有搜索框") }
        // 当作打了字：经搜索框的编辑器插入（只改 stringValue 系统查找栏收不到）
        guard let editor = field.currentEditor() as? NSTextView else { throw SelfTestFailure("搜索框没在编辑") }
        editor.selectAll(nil)
        editor.insertText("独角兽", replacementRange: editor.selectedRange())
        await x.sleep(0.5)
        func selected() async -> String? {
            await v.selfTestRun("""
                const s = getSelection(); if (!s || s.rangeCount === 0) return null;
                const n = s.anchorNode; const e = n && (n.nodeType === 1 ? n : n.parentElement);
                return s.toString() + '|' + (e && e.id)
                """) as? String
        }
        editor.insertNewline(nil)   // 搜索框里回车 = 开始找（不是边打字边找，见 `WebDocView` init）
        ok = await poll(3) { await selected() == "独角兽|m1" }
        let first = await selected()
        c.findNextInReader(nil)
        let ok2 = await poll(3) { await selected() == "独角兽|m2" }
        x.check(ok && ok2, "回车选中第一只、⌘G 选中第二只（\(first ?? "无") → \(await selected() ?? "无")）")
        c.findPreviousInReader(nil)
        ok = await poll(3) { await selected() == "独角兽|m1" }
        x.check(ok, "上一处：回到第一只（\(await selected() ?? "无")）")
        let listItem = NSMenuItem(title: "", action: #selector(ReaderWindowController.toggleSearchResultsList(_:)), keyEquivalent: "")
        x.check(!c.validateMenuItem(listItem), "网页里 ⌥⌘F（搜索结果列表）灰着")
        v.performFind(.hideFindInterface)
        _ = await x.wait(2) { !v.selfTestFindBarShown }
        x.check(!v.selfTestFindBarShown && v.selfTestFindField?.isDescendant(of: v) != true, "收起：查找栏从网页上拆掉")
        let fr = c.window?.firstResponder as? NSView
        x.check(fr?.isDescendant(of: v) == true, "收起时焦点在搜索框里：还给网页（\(fr.map { "\(type(of: $0))" } ?? "无")）")

        // ④ 带锚点重开：不被记下的滚动位置拽回去（滚动脚本最多 6 秒内会反复滚回记下的位置）
        _ = await v.selfTestRun("window.scrollTo(0, 5000); return 1")
        await x.sleep(0.8)   // 停手 0.3 秒才记
        for c in opened where c !== x.c { x.dismiss(c) }
        opened.removeAll()
        if (x.c.selfTestPage as? WebDocView)?.webId == w.id { x.dismiss(x.c) }   // 换回 PDF：网页视图拆掉
        await x.sleep(0.4)
        _ = try await open(["path": "index.html", "anchor": "s1"])
        _ = await x.wait(4) { view()?.selfTestURLPath == "/index.html" }
        guard let v2 = view() else { throw SelfTestFailure("重开网页标签没出来") }
        _ = await poll(4) { await near(v2, "s1") }
        await x.sleep(1.5)
        ok = await near(v2, "s1")
        x.check(ok, "带锚点重开：停在 #s1，没被记下的位置（5000）拽回去")
    }
}
#endif
