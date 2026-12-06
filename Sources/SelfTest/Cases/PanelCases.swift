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
        NotificationCenter.default.post(name: .scheduleDidChange, object: x.ws)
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
        x.check(c[.sidebarReload] == 0, "答对 3 道新题：侧栏整棵重建 \(c[.sidebarReload]) 次（应为 0）")
        x.metric("就地改了 \(c[.sidebarExerciseRows]) 行次的「已做 / 共」")
        // 答错：错题本那一支多了一道（行的结构变了），照旧整棵重建
        try x.ws.recordExerciseAttempt(id: writes[3].id, kind: .single, response: ExerciseResponse(keys: ["B"]), correct: false, elapsedMs: 1000)
        let wrongShown = await x.wait(2) {
            sb.selfTestExerciseDone(rowID: all) == .some(4) && sb.selfTestExerciseDone(rowID: ExerciseScope.wrongDocument(x.docId).rowID) != nil
        }
        await x.sleep(0.3)
        c = Probe.take()
        x.check(wrongShown, "答错 1 道：已做 4 道，错题本下出现这本书（整棵重建 \(c[.sidebarReload]) 次）")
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
        x.metric("侧栏整棵重建 \(c[.sidebarReload]) 次")
        let again = try? await x.ws.importPDF(at: urls[0])
        x.check(again?.isNew == false && x.ws.documents.count == before + n, "同一份文件再导一次：认出是同一本，不重复加")
    }
}
#endif
