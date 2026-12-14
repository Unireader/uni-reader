#if DEBUG
import AppKit
import UniCore
import UniStore

/// ⌘P 快速打开（`QUICK-OPEN-PLAN.md` §5 第 58、60、62 条，§6.5 第 66、67 条，§9 末句，原写「待用户实测」；分拣见
/// `records/MANUAL-CHECKS-TRIAGE.md`）：面板摆在窗口上方居中、再按 / Esc 收起；选一条打开到弹出它的那个标签；
/// 两千道题的工作区里弹出时主线程占得少、第二次弹出直接用缓存、新导入的题再弹出能搜到。
@MainActor
enum QuickOpenCases {
    static func quickOpen(_ x: SelfTestContext) async throws {
        let q = QuickOpenController.shared
        defer { q.close(); x.c.tabs.focusWindow() }
        guard let win = x.c.window else { throw SelfTestFailure("没有阅读窗") }

        // 58：上方居中弹出；再按一次 / Esc 收起
        q.toggle(for: x.c)
        x.check(q.panel.isVisible && q.panel.parent === win, "⌘P：面板弹出、挂在这扇阅读窗上")
        let dx = abs(q.panel.frame.midX - win.frame.midX), above = q.panel.frame.maxY <= win.frame.maxY && q.panel.frame.minY > win.frame.midY
        x.check(dx < 2 || !(win.screen?.visibleFrame.contains(win.frame) ?? true), "水平居中（差 \(Int(dx)) pt）")
        x.check(above, "在窗口上半部（面板 \(Int(q.panel.frame.minY))…\(Int(q.panel.frame.maxY))，窗口 \(Int(win.frame.minY))…\(Int(win.frame.maxY))）")
        q.toggle(for: x.c)
        x.check(!q.panel.isVisible, "再按一次 ⌘P：收起")
        q.show(for: x.c)
        if let tv = q.field.currentEditor() as? NSTextView {
            _ = q.control(q.field, textView: tv, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        } else { q.close() }
        x.check(!q.panel.isVisible, "Esc：收起")

        // 60：输书名筛出来，打开到弹出它的这个标签
        let dir = x.out.appendingPathComponent("data/quick-open", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let pdf = dir.appendingPathComponent("自测快速打开-\(UUID().uuidString.prefix(4)).pdf")
        try Fixtures.makeTextPDF(at: pdf, pages: 2)
        let doc = try await x.ws.importPDF(at: pdf).document
        func items() -> [QuickOpenItem] { q.rows.compactMap(\.item) }
        func search(_ text: String) async {
            q.field.stringValue = text
            q.refilter()
            await x.sleep(0.2)
        }
        q.show(for: x.c)
        _ = await x.wait(3) { !q.all.isEmpty }
        await search(doc.title)
        let hit = items().first { $0.target == .document(doc.id) }
        x.check(hit != nil, "输书名：结果里有这本（\(items().count) 条）")
        // 打开 = 侧栏单击那一套（同目录共用标签：可能另开一个标签），查「这个工作区里有一个标签显示了这本、在同一个标签组里」
        func showing() -> ReaderWindowController? { x.ws.readers.all.first { $0.tabs.tab.docID == doc.id } }
        func sameGroup(_ c: ReaderWindowController?) -> Bool {
            guard let w = c?.window else { return false }
            return w === win || (w.tabGroup != nil && w.tabGroup === win.tabGroup)
        }
        if let hit { q.open(hit) }
        _ = await x.wait(3) { showing() != nil }
        x.check(!q.panel.isVisible && sameGroup(showing()), "回车打开：面板收起、这本开在这扇的标签组里（同侧栏单击）")
        if let c3 = showing(), c3 !== x.c { x.dismiss(c3) } else { x.c.tabs.tab.select(x.docId) }

        // 62：在另一个标签（另一扇窗口）里弹出，就开到那里
        if let delegate = AppDelegate.shared, let c2 = delegate.spawnTab(after: x.c.tabs, select: true) {
            defer { x.dismiss(c2) }
            q.show(for: c2)
            x.check(q.panel.parent === c2.window, "在另一扇里按 ⌘P：面板挂在那一扇上")
            _ = await x.wait(3) { !q.all.isEmpty }
            await search(doc.title)
            x.check(q.reader === c2, "这时候打开的去处是那一扇")
            if let h = items().first(where: { $0.target == .document(doc.id) }) { q.open(h) }
            _ = await x.wait(3) { showing() != nil }
            x.check(showing() != nil && x.c.tabs.tab.docID == x.docId, "从那一扇打开：书开出来了，原来那扇的内容不动")
            if let c3 = showing(), c3 !== c2, c3 !== x.c { x.dismiss(c3) }
        }

        // 66 / 67 / §9：两千道题，弹出时主线程占多久；第二次弹出用缓存；新导入的题能搜到
        let drafts = try (0..<2000).map { i -> ExerciseDraft in
            let input = ExerciseInput(page: 1, type: "single", number: "Q\(i)", section: nil, stem: "自测快速打开第 \(i) 题",
                                      options: [(key: "A", text: "甲"), (key: "B", text: "乙")], answer: "A", answerSource: "book",
                                      explanation: nil, region: nil, figure: nil)
            return try ExerciseImport.validate(input, seq: 5000 + i).get()
        }
        let writes = try x.ws.importExercises(documentId: doc.id, drafts, source: "selftest")
        defer { try? x.ws.trashExercises(ids: writes.map(\.id)) }
        let wsKey = x.ws.store?.workspaceId ?? x.ws.folder?.path ?? ""
        q.heavyCache[wsKey] = nil
        var t0 = Date()
        q.show(for: x.c)
        q.reload(keepSelection: true)          // 弹出后下一拍那次取条目（同步部分在主线程上）
        let firstMs = Date().timeIntervalSince(t0) * 1000
        _ = await x.wait(15) { q.heavyCache[wsKey] != nil }
        x.metric("⌘P 两千道题：弹出 + 取条目主线程 \(Int(firstMs))ms")
        x.check(firstMs < 400, "两千道题：弹出 + 取条目主线程 < 400ms（\(Int(firstMs))ms，题在后台建）")
        x.check(q.heavyCache[wsKey]?.items.count ?? 0 >= 2000, "单道题后台建好、进了缓存（\(q.heavyCache[wsKey]?.items.count ?? 0) 条）")
        t0 = Date()
        for k in 0..<10 { q.field.stringValue = "第 \(k * 37) 题"; q.refilter() }
        let typeMs = Date().timeIntervalSince(t0) * 1000 / 10
        x.metric("⌘P 两千道题：打一个字重筛 \(Int(typeMs))ms")
        x.check(typeMs < 150, "两千道题：每打一个字重筛 < 150ms（\(Int(typeMs))ms）")
        q.close()

        q.show(for: x.c)
        q.reload(keepSelection: true)
        x.check(q.heavy.count >= 2000, "第二次弹出：同步那一下就用上了缓存（\(q.heavy.count) 条）")
        q.close()

        let extra = try ExerciseImport.validate(ExerciseInput(page: 1, type: "single", number: "Z9", section: nil, stem: "自测新导入的那道独特题",
                                                              options: [(key: "A", text: "甲"), (key: "B", text: "乙")], answer: "A",
                                                              answerSource: "book", explanation: nil, region: nil, figure: nil), seq: 9999).get()
        let more = try x.ws.importExercises(documentId: doc.id, [extra], source: "selftest")
        defer { try? x.ws.trashExercises(ids: more.map(\.id)) }
        q.show(for: x.c)
        _ = await x.wait(10) { q.heavy.contains { $0.title.contains("独特题") || $0.detail.contains("独特题") } }
        await search("独特题")
        x.check(items().contains { if case .exercise = $0.target { return true }; return false }, "新导入的题：再弹出能搜到")
    }

    /// 第 59 条：空输入时最近打开的在前（按打开时间，最近的最前）、习题组在后；网页也列（§10，2026-12-14）、点开是网页标签。
    static func quickOpenBrowse(_ x: SelfTestContext) async throws {
        let q = QuickOpenController.shared, ws = x.ws
        defer { q.close(); x.c.tabs.focusWindow() }
        let tag = String(UUID().uuidString.prefix(4))
        let note = try ws.createNote(title: "自测最近笔记\(tag)")
        let board = try ws.createBoard(title: "自测最近画板\(tag)")
        let web = try ws.createWebDoc(title: "自测最近网页\(tag)", files: ["index.html": Data("<p>自测</p>".utf8)], entry: "index.html")
        defer { try? ws.trashWebDoc(id: web.id) }
        defer { if let u = ws.noteURL(note) { try? FileManager.default.trashItem(at: u, resultingItemURL: nil) }; ws.refreshNotes() }
        let r = try await x.app.mcp.catalog.call(name: "import_exercises", arguments: [
            "workspace": ws.folder?.path ?? "", "group": "自测最近分组\(tag)", "exercises": [["number": "1", "type": "subjective", "stem": "题"]],
        ], context: MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: true))
        let made = ((r["structuredContent"] as? MCPObject)?["results"] as? [MCPObject])?.compactMap { $0["id"] as? String } ?? []
        defer { try? ws.trashExercises(ids: made) }
        ws.webDocWasOpened(id: web.id)
        await x.sleep(0.05)
        // 笔记建得比网页早、打开得比网页晚：从前 `noteWasOpened` 只写库，内存里还是建的时候，会排到网页后面（2026-12-14 修）
        ws.noteWasOpened(note)
        await x.sleep(0.05)
        ws.boardWasOpened(id: board.id)       // 最后打开的是画板

        q.show(for: x.c)
        q.field.stringValue = ""
        q.refilter()
        _ = await x.wait(3) { q.rows.contains { if case .item(let it) = $0 { return it.title == board.title }; return false } }
        let items = q.rows.compactMap { row -> QuickOpenItem? in if case .item(let it) = row { return it }; return nil }
        x.check(items.prefix(3).map(\.title) == [board.title, note.title, web.title],
                "空输入：按打开先后，最近的最前（\(items.prefix(3).map(\.title))）")
        let lastFile = items.lastIndex { QuickOpenMatch.Mode.files.kinds.contains($0.kind) } ?? -1
        let firstGroup = items.firstIndex { $0.kind == .exerciseGroup } ?? Int.max
        x.check(firstGroup != Int.max && firstGroup > lastFile, "习题组排在文件后面（文件到第 \(lastFile + 1) 条，习题组从第 \(firstGroup + 1) 条起）")

        // 搜网页名：落在「网页」一组，打开 = 网页标签
        q.field.stringValue = "自测最近网页\(tag)"
        q.refilter()
        let hit = q.rows.compactMap(\.item).first { $0.kind == .web }
        x.check(hit?.title == web.title, "搜网页名：网页一组里有它（\(q.rows.compactMap(\.item).map(\.title))）")
        func showing() -> ReaderWindowController? { ws.readers.all.first { $0.tabs.tab.webDocID == web.id } }
        if let hit { q.open(hit) }
        _ = await x.wait(3) { showing() != nil }
        x.check(showing() != nil, "点开搜到的网页：有一个标签显示着这个网页（同侧栏单击）")
        if let c3 = showing(), c3 !== x.c { x.dismiss(c3) }
    }

    /// §6.5 第 66 条：没开过、自带几百项目录的大书——第一次 ⌘P 立刻弹出（目录在后台解析，弹出那一下主线程不等它）；
    /// 弹出时还搜不到它的目录项，稍后解析好了能搜到、点开到那一页。
    static func quickOpenTOC(_ x: SelfTestContext) async throws {
        let q = QuickOpenController.shared, ws = x.ws, tag = String(UUID().uuidString.prefix(4))
        defer { q.close(); x.c.tabs.focusWindow() }
        let dir = x.out.appendingPathComponent("data/quick-open-toc", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let pdf = dir.appendingPathComponent("自测大目录-\(tag).pdf")
        try Fixtures.makeTextPDF(at: pdf, pages: 120, outline: (0..<600).map { "大目录\(tag)第\($0)节" })
        let doc = try await ws.importPDF(at: pdf).document
        defer { try? ws.trashDocument(id: doc.id) }
        x.check(!ws.readers.tabs.contains { $0.docID == doc.id }, "前提：这本书没开着")

        let meter = MainBusyMeter()
        meter.start()
        let t0 = CFAbsoluteTimeGetCurrent()
        q.show(for: x.c)
        q.field.stringValue = "大目录\(tag)第417节"
        q.refilter()
        let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        func tocHit() -> QuickOpenItem? {
            q.rows.lazy.compactMap { row -> QuickOpenItem? in if case .item(let it) = row { return it }; return nil }
                .first { if case .toc(let d, _, _, let label) = $0.target { return d == doc.id && label.contains("第417节") }; return false }
        }
        let early = tocHit()
        x.check(ms < 60, "第一次 ⌘P：弹出 + 搜一遍 \(Int(ms)) ms（线 60 ms，目录不在这一下里解析）")
        x.check(early == nil, "弹出那一刻：这本书的目录还没解析好、搜不到")
        _ = await x.wait(5) { q.refilter(); return tocHit() != nil }
        meter.stop()
        x.check(meter.longest * 1000 < 100, "等目录的这段时间主线程最长一拍 \(Int(meter.longest * 1000)) ms（线 100 ms）")
        guard let hit = tocHit() else { x.check(false, "稍后：解析好了、搜得到目录项"); return }
        x.check(true, "稍后：解析好了、搜得到那一项目录（\(hit.title)）")
        if case .toc(_, let page, _, _) = hit.target { x.check(page == 417 % 120, "目录项指着第 \(417 % 120 + 1) 页（\(page + 1)）") }
    }
}
#endif
