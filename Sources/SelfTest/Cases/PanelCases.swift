#if DEBUG
import AppKit
import UniCore

/// 窗口与面板用例：Inspector、拖窗口、缩略图、习题侧栏、全工作区搜索、批量导入。
@MainActor
enum PanelCases {
    static func inspector(_ x: SelfTestContext) async throws {
        let insp = x.c.selfTestInspector
        let had = x.inkSnapshot()
        x.c.setInspector(open: false)
        await x.sleep(0.7)
        x.check(x.c.selfTestInspectorCollapsed, "Inspector 收起")
        _ = Probe.take()
        for i in 0..<10 { _ = await x.goto(page: 10 + i) }
        var c = Probe.take()
        x.check(c[.inspectorRefresh] == 0, "收起时翻 10 页：Inspector 刷新 \(c[.inspectorRefresh]) 次（应为 0）")

        x.c.setInspector(open: true)
        insp.show(tab: .info)
        await x.sleep(0.8)
        let cur = x.s.currentPageIndex
        x.check(insp.selfTestProgressText == progressText(x, page: cur),
              "展开后信息页的进度是当前页（\(insp.selfTestProgressText ?? "无") / 应为 \(progressText(x, page: cur))）")
        _ = Probe.take()
        _ = await x.goto(page: 40)
        await x.sleep(0.3)
        c = Probe.take()
        x.check(insp.selfTestProgressText == progressText(x, page: 40),
              "翻到第 41 页：进度跟着变（\(insp.selfTestProgressText ?? "无")）")
        x.check(c[.inspectorRebuild] == 0, "翻页不整列重建（重建 \(c[.inspectorRebuild]) 次）")

        insp.show(tab: .today)
        await x.sleep(0.6)
        _ = Probe.take()
        await x.drawStrokes(count: 2, row0: 9)
        await x.sleep(0.5)
        c = Probe.take()
        x.check(c[.inspectorToday] == 0, "「今天」页开着时写字：不查日程（查了 \(c[.inspectorToday]) 次）")
        x.check(c[.inspectorInkSummary] == 0, "不在笔迹分区：写字不查笔迹汇总（查了 \(c[.inspectorInkSummary]) 次）")
        x.ws.emit(.scheduleChanged)
        await x.sleep(0.5)
        c = Probe.take()
        x.check(c[.inspectorToday] >= 1, "日程变了：「今天」页重读（\(c[.inspectorToday]) 次）")

        await x.resetInspector()
        await x.removeInk(addedSince: had)
    }

    /// Inspector 信息页上那行进度应有的样子。
    private static func progressText(_ x: SelfTestContext, page: Int) -> String {
        let n = x.ws.document(id: x.docId)?.pageCount ?? x.pageCount
        let cur = min(page + 1, max(1, n))
        let pct = n > 0 ? Int((Double(cur) / Double(n) * 100).rounded()) : 0
        return "\(cur) / \(n) · \(pct)%"
    }

    static func windowFrame(_ x: SelfTestContext) async throws {
        guard let w = x.c.window else { throw SelfTestFailure("没有窗口") }
        let frame0 = w.frame
        _ = Probe.take()
        var f = frame0
        for _ in 0..<20 {
            f.origin.x += 2
            w.setFrame(f, display: true)
            await x.sleep(0.012)
        }
        let during = Probe.take()[.windowSaveFrame]
        await x.sleep(0.8)
        let after = Probe.take()[.windowSaveFrame]
        x.check(during == 0, "挪窗口 20 帧：拖动中存位置 \(during) 次（应为 0）")
        x.check(after == 1, "停手后存了 \(after) 次（应为 1）")
        w.setFrame(frame0, display: true)   // 摆回
    }

    static func thumbs(_ x: SelfTestContext) async throws {
        guard let w = x.c.window else { throw SelfTestFailure("没有窗口") }
        let frame0 = w.frame
        let insp = x.c.selfTestInspector
        x.c.setInspector(open: true)
        await x.sleep(0.7)
        _ = Probe.take()
        let t0 = Date()
        insp.show(tab: .thumbnails)
        await x.sleep(0.6)
        var c = Probe.take()
        x.check(c[.thumbsAspectPDF] == 0, "切到缩略图：没有逐页取 PDFPage（\(c[.thumbsAspectPDF]) 次）")
        x.metric("切到缩略图到这里 \(x.ms(since: t0))（含等待 600ms）")
        var f = w.frame
        for _ in 0..<10 {
            f.size.height -= 6
            f.origin.y += 6
            w.setFrame(f, display: true)
            await x.sleep(0.03)
        }
        await x.sleep(0.4)
        c = Probe.take()
        x.check(c[.thumbsNoteHeights] == 0, "只改窗口高度 10 次：整表重报行高 \(c[.thumbsNoteHeights]) 次（应为 0）")
        w.setFrame(frame0, display: true)
        await x.resetInspector()
    }

    static func exercise(_ x: SelfTestContext) async throws {
        guard let sb = x.c.selfTestSidebar else { throw SelfTestFailure("侧栏不在") }
        let drafts = (0..<6).map { i in
            ExerciseDraft(page: i, seq: i, kind: .single, number: "\(i + 1)", section: "",
                          payload: ExercisePayload(stem: "自测题 \(i + 1)",
                                                   options: [ExerciseOption(key: "A", text: "甲"), ExerciseOption(key: "B", text: "乙")],
                                                   answer: ["A"], answerSource: "book"))
        }
        let writes = try x.ws.importExercises(documentId: x.docId, drafts, source: "selftest")
        x.check(writes.count == 6, "导入 6 道选择题（写了 \(writes.count) 道）")
        let all = ExerciseScope.all.rowID, book = ExerciseScope.document(x.docId).rowID
        let shown = await x.wait(3) { sb.selfTestExerciseDone(rowID: all) == .some(0) }
        x.check(shown, "侧栏出现习题段，「全部」那一行已做 0 道")
        await x.sleep(0.3)
        _ = Probe.take()
        var followed = true
        for (k, w) in writes.prefix(3).enumerated() {
            try x.ws.recordExerciseAttempt(id: w.id, kind: .single, response: ExerciseResponse(keys: ["A"]), correct: true, elapsedMs: 1000)
            if !(await x.wait(2) { sb.selfTestExerciseDone(rowID: all) == .some(k + 1) }) { followed = false }
        }
        await x.sleep(0.3)
        var c = Probe.take()
        x.check(followed && sb.selfTestExerciseDone(rowID: book) == .some(3),
              "答对 3 道新题：「全部」和这本书那一行都跟到已做 3 道")
        x.check(c[.sidebarReload] == 0 && c[.sidebarLibrary] == 0 && c[.sidebarNotes] == 0,
                "答对 3 道新题：侧栏整棵重建 \(c[.sidebarReload]) 次、书库段 \(c[.sidebarLibrary]) 次、笔记段 \(c[.sidebarNotes]) 次（都应为 0）")
        x.metric("习题段更新 \(c[.sidebarExercises]) 次，重画了 \(c[.sidebarRowsReloaded]) 行次")
        // 答错：错题本那一支多了一道（行的结构变了），按身份插进去
        try x.ws.recordExerciseAttempt(id: writes[3].id, kind: .single, response: ExerciseResponse(keys: ["B"]), correct: false, elapsedMs: 1000)
        let wrongShown = await x.wait(2) {
            sb.selfTestExerciseDone(rowID: all) == .some(4) && sb.selfTestExerciseDone(rowID: ExerciseScope.wrongDocument(x.docId).rowID) != nil
        }
        await x.sleep(0.3)
        c = Probe.take()
        x.check(wrongShown && c[.sidebarReload] == 0, "答错 1 道：已做 4 道，错题本下出现这本书（整棵重建 \(c[.sidebarReload]) 次，应为 0）")
        let m = sb.selfTestMismatch()
        x.check(m == nil, "侧栏和按现在的数据重建的树一致\(m.map { "：\($0)" } ?? "")")
    }

    static func search(_ x: SelfTestContext) async throws {
        guard let index = SearchService.index(for: x.ws) else { throw SelfTestFailure("开不了搜索索引") }
        let books = x.ws.documents.count
        _ = Probe.take()
        let t0 = Date()
        let sources = SearchSources.all(for: x.ws)
        let listMs = Date().timeIntervalSince(t0) * 1000
        var c = Probe.take()
        x.check(c[.searchFileLookup] == 0, "主线程抄来源清单：不查书的文件位置（查了 \(c[.searchFileLookup]) 次，应为 0）")
        x.metric("来源 \(sources.count) 个（书 \(books) 本），主线程抄清单 \(String(format: "%.2f", listMs))ms")
        let t1 = Date()
        let done = await index.refresh(sources, budget: 60, embedder: nil)
        c = Probe.take()
        x.check(done, "索引对完（\(x.ms(since: t1))）")
        x.check(c[.searchFileLookupOnMain] == 0 && c[.searchFileLookup] == books,
              "书的文件位置在索引线程上查：\(c[.searchFileLookup]) 次（应为 \(books)，每本一次），主线程上 \(c[.searchFileLookupOnMain]) 次")
        let r = await index.keyword("lazy dog 1233", filter: .init(kinds: ["pdf"]), limit: 5)
        x.check(r.hits.contains { $0.owner == x.docId && $0.page == 12 },
              "搜「lazy dog 1233」命中第 13 页（前几条：\(r.hits.prefix(3).map { "\($0.page.map { $0 + 1 } ?? 0)" }.joined(separator: ", ")) 页）")
    }

    static func importBooks(_ x: SelfTestContext) async throws {
        let dir = x.out.appendingPathComponent("data/import", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let n = 12
        let urls = try (0..<n).map { i -> URL in
            let u = dir.appendingPathComponent("selftest-import-\(i + 1).pdf")
            try Fixtures.makeTextPDF(at: u, pages: 3 + i)   // 页数各不相同 → 内容不同、hash 不同
            return u
        }
        let before = x.ws.documents.count
        _ = Probe.take()
        let t0 = Date()
        var pagesOK = true
        for (i, u) in urls.enumerated() {
            guard let r = try? await x.ws.importPDF(at: u) else { pagesOK = false; continue }
            if !r.isNew || r.document.pageCount != 3 + i { pagesOK = false }
        }
        let ms = x.ms(since: t0)
        await x.sleep(0.3)
        let c = Probe.take()
        x.check(x.ws.documents.count == before + n && pagesOK, "导入 \(n) 本：书库 \(before) → \(x.ws.documents.count) 本，都是新书、页数对（\(ms)）")
        x.check(c[.wsRefreshNotes] == 0, "导入时重扫笔记目录 \(c[.wsRefreshNotes]) 次（应为 0）")
        x.check(c[.sidebarReload] == 0 && c[.sidebarNotes] == 0 && c[.sidebarBoards] == 0 && c[.sidebarWeb] == 0
                && (1...n).contains(c[.sidebarLibrary]),
                "导入 \(n) 本：侧栏只更新书库段 \(c[.sidebarLibrary]) 次（1…\(n)），整棵重建 \(c[.sidebarReload]) 次、"
                + "笔记 / 画板 / 网页段 \(c[.sidebarNotes]) / \(c[.sidebarBoards]) / \(c[.sidebarWeb]) 次（都应为 0）")
        if let sb = x.c.selfTestSidebar {
            let m = sb.selfTestMismatch()
            x.check(m == nil, "导入后侧栏和重建的树一致\(m.map { "：\($0)" } ?? "")")
        }
        let again = try? await x.ws.importPDF(at: urls[0])
        x.check(again?.isNew == false && x.ws.documents.count == before + n, "同一份文件再导一次：认出是同一本，不重复加")
    }

    /// 侧栏按段增量更新（清理方案 T5）：书换分组 / 改组名 / 调顺序 / 解散分组、建笔记目录和笔记、建 / 改名 / 删画板，
    /// 每一步只更新对应的段、不整棵重建，更新完和按现在的数据重建的树逐行一致；选中的书跟着走。
    static func sidebarSegments(_ x: SelfTestContext) async throws {
        guard let sb = x.c.selfTestSidebar else { throw SelfTestFailure("侧栏不在") }
        let ws = x.ws
        if ws.documents.count < 2 {   // 单独跑时书库里只有自测那一本：补一本（不靠 `import` 先跑）
            let u = x.out.appendingPathComponent("data/selftest-sidebar.pdf")
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Fixtures.makeTextPDF(at: u, pages: 2)
            _ = try await ws.importPDF(at: u)
            await x.sleep(0.3)
        }
        let order0 = ws.documentsInSidebarOrder.map(\.id)
        guard order0.count >= 2, let other = order0.first(where: { $0 != x.docId }) else { throw SelfTestFailure("书库里不到两本书") }
        let tabRow = x.pdfTab.rowID
        let names: [ProbeKey: String] = [.sidebarLibrary: "书库段", .sidebarNotes: "笔记段", .sidebarBoards: "画板段", .sidebarWeb: "网页段"]
        @discardableResult
        func step(_ what: String, only seg: ProbeKey, _ change: () throws -> Void) async rethrows -> ProbeCounts {
            _ = Probe.take()
            try change()
            await x.sleep(0.2)
            let m = sb.selfTestMismatch()
            let c = Probe.take()
            let touched = names.keys.filter { $0 != seg && c[$0] > 0 }.compactMap { names[$0] }
            x.check(m == nil && c[.sidebarReload] == 0 && c[seg] >= 1 && touched.isEmpty,
                    "\(what)：只更新\(names[seg] ?? "") \(c[seg]) 次，整棵重建 \(c[.sidebarReload]) 次\(touched.isEmpty ? "" : "，还动了 \(touched)")"
                    + (m.map { "；不一致：\($0)" } ?? "，和重建的树一致"))
            return c
        }
        let selected0 = sb.selfTestSelected
        await step("两本书放进新分组", only: .sidebarLibrary) { ws.setGroup(ids: [x.docId, other], group: "自测甲") }
        x.check(sb.selfTestSelected == selected0 && sb.selfTestExpanded("§group:自测甲") == true,
                "换了分组：选中的还是 \(selected0)（现在 \(sb.selfTestSelected)，标签 \(tabRow ?? "-")），新分组展开着")
        // 右键菜单（清理方案 80.2 拆了建菜单的函数）：分组段头、书（单选、本地工作区）各该有的项，按顺序
        func inOrder(_ want: [String], _ got: [String]?) -> Bool {
            guard var rest = got?[...] else { return false }
            for w in want { guard let i = rest.firstIndex(of: w) else { return false }; rest = rest[(i + 1)...] }
            return true
        }
        let groupMenu = sb.selfTestMenuTitles { $0 == "§group:自测甲" }
        x.check(inOrder([L("Rename Group…"), L("Delete Group")], groupMenu), "分组段头的菜单：\(groupMenu ?? [])")
        let docMenu = sb.selfTestMenuTitles { $0 == other }
        x.check(inOrder([L("Open in New Tab"), L("Open in New Window"), L("Rename…"), L("OCR All Pages"), L("Move Up"), L("Move Down"),
                         L("Move to Group"), L("Move to Group") + " › " + L("No Group"), L("Move to Group") + " › 自测甲",
                         L("Move to Group") + " › " + L("New Group…"), L("Show Workspace in Finder"),
                         L("Link as Same Document"), L("Delete")], docMenu)
                && !(docMenu ?? []).contains(L("Download from Server")) && !(docMenu ?? []).contains(L("Keep Offline"))
                && !(docMenu ?? []).contains(L("Remove Local File…")),
                "书的菜单（本地工作区没有「从服务器下载 / 保持离线 / 移除本机文件」那组）：\(docMenu ?? [])")
        // 阅读区右键也有「OCR 全部页」（后台 OCR，2026-12-11）
        if let rv = x.c.selfTestReaderView, let win = rv.window,
           let e = NSEvent.mouseEvent(with: .rightMouseDown, location: rv.convert(NSPoint(x: rv.bounds.midX, y: rv.bounds.midY), to: nil),
                                      modifierFlags: [], timestamp: 0, windowNumber: win.windowNumber, context: nil,
                                      eventNumber: 0, clickCount: 1, pressure: 1) {
            let titles = rv.readerContextMenu(e)?.items.map(\.title) ?? []
            x.check(titles.last == L("OCR All Pages"), "阅读区右键菜单最后一项是「OCR 全部页」：\(titles)")
        } else {
            x.check(false, "阅读区不在，看不了右键菜单")
        }
        await step("分组改名", only: .sidebarLibrary) { ws.renameGroup(from: "自测甲", to: "自测乙") }
        try await step("整份书库倒过来排", only: .sidebarLibrary) { try ws.reorderDocuments(order0.reversed()) }
        await step("解散分组", only: .sidebarLibrary) { ws.renameGroup(from: "自测乙", to: "") }
        try await step("顺序摆回去", only: .sidebarLibrary) { try ws.reorderDocuments(order0) }
        x.check(sb.selfTestSelected == selected0, "书库来回改完：选中的还是那本（\(sb.selfTestSelected)）")
        // 笔记：新目录 + 里面一篇
        var folder = ""
        try await step("建笔记目录", only: .sidebarNotes) { folder = try ws.createNoteFolder(named: "自测目录") }
        let folderMenu = sb.selfTestMenuTitles { $0.hasPrefix("§folder:") && $0.hasSuffix(":" + folder) }
        x.check(inOrder([L("New Note Here"), L("New Folder…"), L("Show in Finder")], folderMenu), "笔记目录的菜单：\(folderMenu ?? [])")
        var note: NoteRef?
        try await step("目录里建一篇笔记", only: .sidebarNotes) { note = try ws.createNote(title: "自测笔记", folder: folder) }
        // 画板：建 / 改名（只重画那一行）/ 删
        var board: BoardNote?
        try await step("建画板", only: .sidebarBoards) { board = try ws.createBoard(title: "自测画板") }
        if let b = board {
            let c = await step("画板改名", only: .sidebarBoards) { ws.renameBoard(id: b.id, title: "自测画板二") }
            x.check(c[.sidebarRowsReloaded] == 1, "画板改名：只重画那一行（重画了 \(c[.sidebarRowsReloaded]) 行）")
            try await step("删画板（进回收站）", only: .sidebarBoards) { try ws.trashBoard(id: b.id) }
        }
        // 收拾：删笔记与目录
        if let note { try? ws.deleteNote(note) }
        if let root = ws.noteRootURL(NoteRoot.workspaceRoot(name: "")) {
            try? FileManager.default.removeItem(at: root.appendingPathComponent(folder))
        }
        ws.refreshNotes()
        await x.sleep(0.2)
        let m = sb.selfTestMismatch()
        x.check(m == nil, "收拾完和重建的树一致\(m.map { "：\($0)" } ?? "")")
    }
}
#endif
