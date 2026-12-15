#if DEBUG
import AppKit
import UniCore
import UniStore
import UniSync

/// 别的标签上的用例：画板、Markdown 笔记、MCP「现在开着什么」、标签换内容。每项都把自己开的标签关掉。
@MainActor
enum TabCases {
    static func boardBatch(_ x: SelfTestContext) async throws {
        let b = try x.ws.createBoard(title: "自测画板")
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let (bc, tab) = try delegate.show(.board(b.id), in: x.ws, activate: false)
        defer { x.dismiss(bc) }
        let s = tab.session
        guard await x.wait(5, { s.isBoard && s.board?.id == b.id }) else { throw SelfTestFailure("画板没开出来") }
        await x.sleep(0.5)
        let n = 150
        let batch = (0..<n).map { k -> InkStroke in
            let x0 = Double(k % 15) * 60, y0 = Double(k / 15) * 40
            let pts = (0..<40).map { i in InkPoint(x0 + Double(i), y0 + 5 * sin(Double(i) / 4), 0.5) }
            return InkStroke(page: 0, color: .defaultInk, width: 2, type: .ballpoint, points: pts, padId: b.id)
        }
        func rows() -> Int { ((try? x.ws.store?.boardItems(boardId: b.id.uuidString)) ?? []).filter { $0.kind == InkStroke.boardItemKind }.count }
        func measure(_ label: String, expectRows: Int, inDB: Int, _ change: () -> Void) async {
            let t0 = Date()
            // 落库是订阅里跳一拍才做的：等内存和「已落库」快照对上（只看条数不够：挪动前后条数一样）
            let (c, settled) = await x.counting(change, until: { s.persistedScratchStrokes.isClean(s.scratchStrokes) && rows() == inDB })
            x.check(settled && c[.boardStrokeBatch] == 1 && c[.boardStrokeRows] == expectRows,
                  "\(label)：一个事务写了 \(c[.boardStrokeRows]) 条（应为 \(expectRows)，事务 \(c[.boardStrokeBatch]) 次），库里 \(rows()) 条（\(x.ms(since: t0))）")
        }
        await measure("一次加 \(n) 笔", expectRows: n, inDB: n) { s.scratchStrokes.append(contentsOf: batch) }
        let ids = Set(batch.map(\.id))
        await measure("整体挪一下", expectRows: n, inDB: n) {
            s.scratchStrokes = s.scratchStrokes.map { st in
                guard ids.contains(st.id) else { return st }
                var m = st
                m.points = st.points.map { InkPoint(Double($0.x) + 7, Double($0.y), Double($0.z)) }
                return m
            }
        }
        let moved = ((try? x.ws.store?.boardItems(boardId: b.id.uuidString)) ?? []).compactMap { InkStroke(boardItem: $0, padId: b.id) }
        let want = Dictionary(uniqueKeysWithValues: s.scratchStrokes.map { ($0.id, $0.points) })
        x.check(moved.count == n && moved.allSatisfy { want[$0.id] == $0.points }, "库里读回的点就是挪过之后的（\(moved.count) 笔逐点相同）")
        await measure("收一笔", expectRows: 1, inDB: n + 1) {
            s.scratchStrokes.append(InkStroke(page: 0, color: .defaultInk, width: 2, type: .ballpoint,
                                              points: [InkPoint(0, 0, 0.5), InkPoint(30, 30, 0.5)], padId: b.id))
        }
        await measure("全部删掉", expectRows: n + 1, inDB: 0) { s.scratchStrokes.removeAll() }
    }

    /// 清理方案 P0-31：画板每次视口变化，「正在写」「分页」「框选」三张全屏图层原来都整屏重画一遍，空的也画。
    static func scratchPanEmpty(_ x: SelfTestContext) async throws {
        let b = try x.ws.createBoard(title: "自测平移")
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let (bc, tab) = try delegate.show(.board(b.id), in: x.ws, activate: false)
        defer { x.dismiss(bc) }
        guard await x.wait(5, { tab.session.isBoard && bc.selfTestScratchPad != nil }), let pad = bc.selfTestScratchPad else {
            throw SelfTestFailure("画板没开出来")
        }
        await x.sleep(0.5)
        _ = Probe.take()
        for i in 0..<30 {
            pad.selfTestPan(dx: CGFloat(i % 2 == 0 ? 12 : -9), dy: 7)
            pad.displayIfNeeded()
            await x.sleep(0.01)
        }
        await x.sleep(0.2)
        let c = Probe.take()
        let draws = c[.scratchLiveDraw] + c[.scratchPagesDraw] + c[.scratchLassoDraw]
        x.check(draws == 0, "平移 30 次：空着的「正在写」/ 分页 / 框选层重画 \(draws) 次（应为 0；正在写 \(c[.scratchLiveDraw])、"
              + "分页 \(c[.scratchPagesDraw])、框选 \(c[.scratchLassoDraw])）")
    }

    /// 草稿纸的页面底图（清理方案第 78 项：出图改走共用的 `PageImageSlots`）：开着「显示页面」的纸出底图，宽度是与平板 / 参考窗
    /// 同一张阶梯里的一档；放大到跨档换成更宽的那一档（换的过程不清空）；持有量报到「草稿纸」名下；关纸后撤掉声明与汇报。
    static func scratchPageImage(_ x: SelfTestContext) async throws {
        let s = x.s
        let pad = x.app.addScratchPad(in: s, page: 3, nx: 0.5, ny: 0.5)
        defer { x.app.removeScratchPad(in: s, id: pad.id) }
        if let i = s.scratchPads.firstIndex(where: { $0.id == pad.id }), !s.scratchPads[i].showPage { s.scratchPads[i].showPage = true }
        guard await x.wait(4, { x.c.selfTestScratchPad != nil }), let v = x.c.selfTestScratchPad else { throw SelfTestFailure("草稿纸没开出来") }
        _ = await x.wait(4) { v.selfTestPageImageWidth > 0 }
        let w0 = v.selfTestPageImageWidth
        x.check(PageWidthPolicy.ladder.contains(w0), "开纸：出了页面底图，宽 \(w0)（阶梯里的一档）")
        let holding = { PageHoldings.shared.snapshot.first { $0.kind == .scratch } }
        x.check(holding()?.imageCount == 1, "持有量报到「草稿纸」名下（\(holding()?.describe ?? "没有")）")
        var blanks = 0
        for _ in 0..<6 { v.selfTestZoom(by: 1.35); if v.selfTestPageImageWidth == 0 { blanks += 1 }; await x.sleep(0.05) }
        _ = await x.wait(3) { v.selfTestPageImageWidth > w0 }
        x.check(v.selfTestPageImageWidth > w0 && PageWidthPolicy.ladder.contains(v.selfTestPageImageWidth) && blanks == 0,
                "放大跨档：换成更宽的一档（\(w0) → \(v.selfTestPageImageWidth)），途中没清空（\(blanks) 次空）")
        x.app.removeScratchPad(in: s, id: pad.id)
        _ = await x.wait(2) { x.c.selfTestScratchPad == nil }
        await x.sleep(0.2)
        x.check(holding() == nil, "关纸后不再报草稿纸的持有量")
    }

    static func markdownEmbed(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("App 没就绪") }
        let src = NoteRoot.workspaceID
        let a = try x.ws.createNote(named: "自测甲", text: "甲的正文\n", in: src, folder: "")
        let b = try x.ws.createNote(named: "自测乙", text: "乙嵌了甲：\n\n![[自测甲]]\n", in: src, folder: "")
        let c = try x.ws.createNote(named: "自测丙", text: "丙的正文\n", in: src, folder: "")
        let (bc, _) = try delegate.show(.markdown(b), in: x.ws, activate: false)
        defer { x.dismiss(bc) }
        await x.sleep(1.0)   // 等笔记标签装好（编辑器订阅存盘通知）
        _ = Probe.take()
        for k in 1...5 {   // 在丙里「打字」：自动保存 5 次
            try x.ws.saveNoteBody(c, text: "丙的正文 \(k)\n")
            await x.sleep(0.1)
        }
        var n = Probe.take()[.mdReloadEmbeds]
        x.check(n == 0, "开着嵌了「甲」的乙，丙存了 5 次：乙重画嵌入 \(n) 次（应为 0）")
        try x.ws.saveNoteBody(a, text: "甲的正文（改过）\n")
        await x.sleep(0.3)
        n = Probe.take()[.mdReloadEmbeds]
        x.check(n == 1, "甲存了 1 次：乙重画嵌入 \(n) 次（应为 1）")
    }

    /// 清理方案 P0-11：严格校验的客户端（Kimi）发现结构化结果里多一个没声明的键、或枚举外的值，就判整次调用失败。
    /// 原来网页 / 图片标签的 `content_type` 不在枚举里、`web_id` / `note_ref` 没声明，不关联 PDF 的习题组多一个 `group`，
    /// 画板在 `get_current_view` 里报成 empty；Agent 面板给 Agent 的上下文对画板 / 网页 / 图片写「No document is open」。
    static func mcpSchemas(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let ws = x.ws
        guard let stateSchema = MCPTools.getState(x.app.mcp).outputSchema, let viewSchema = MCPTools.getCurrentView().outputSchema else {
            throw SelfTestFailure("get_state / get_current_view 没有 outputSchema")
        }
        let bad = MCPSchemaCheck.malformed(stateSchema) + MCPSchemaCheck.malformed(viewSchema)
        x.check(bad.isEmpty, "两份 outputSchema 本身写得对" + (bad.isEmpty ? "" : "：\(bad.prefix(5))"))

        // 每种内容各备一份
        let note = try ws.createNote(title: "自测-MCP-笔记")
        let board = try ws.createBoard(title: "自测-MCP-画板")
        let web = try ws.createWebDoc(title: "自测-MCP-网页", files: ["index.html": Data("<p>自测</p>".utf8)], entry: "index.html")
        guard let noteURL = ws.noteURL(note) else { throw SelfTestFailure("笔记没有文件") }
        let png = noteURL.deletingLastPathComponent().appendingPathComponent("自测-MCP-图片.png")
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        try rep?.representation(using: .png, properties: [:])?.write(to: png)
        let dir = (note.relPath as NSString).deletingLastPathComponent
        let image = NoteRef(sourceID: note.sourceID, relPath: dir.isEmpty ? png.lastPathComponent : dir + "/" + png.lastPathComponent)
        let input = ExerciseInput(page: nil, type: "single", number: "1", section: nil, stem: "1 + 1 = ?",
                                  options: [(key: "A", text: "2"), (key: "B", text: "3")], answer: "A", answerSource: "book",
                                  explanation: nil, region: nil, figure: nil)
        _ = try ws.importExercises(documentId: nil, group: "自测MCP", [try ExerciseImport.validate(input, seq: 0).get()], source: "selftest")
        let group = ExerciseScope.chapter(ExerciseScope.looseId, ["自测MCP"])   // 不关联 PDF 的一组

        let opens: [(kind: String, open: () throws -> DocTabModel)] = [
            ("pdf", { x.c.tabs.open(x.docId) }),
            ("markdown", { x.c.tabs.openMarkdown(note) }),
            ("board", { x.c.tabs.openBoard(board.id) }),
            ("exercises", { x.c.tabs.openExercises(group, newTab: true) }),
            ("schedule", { x.c.tabs.openSchedule() }),
            ("web", { x.c.tabs.openWebDoc(web.id) }),
            ("image", { x.c.tabs.openImage(image) }),
        ]
        func detail(_ e: [String]) -> String { e.isEmpty ? "" : "：" + e.prefix(4).joined(separator: "；") }
        for (kind, open) in opens {
            let tab = try open()
            await x.sleep(0.3)
            guard let c = delegate.readerWindowControllers.first(where: { $0.tabs.tab === tab }) else {
                x.check(false, "\(kind) 标签没开出来"); continue
            }
            defer { x.dismiss(c) }
            let state = MCPFacade.shared.state(mcp: x.app.mcp)
            var e = MCPSchemaCheck.errors(state, against: stateSchema)
            x.check(e.isEmpty, "\(kind) 标签：get_state 符合声明的结构" + detail(e))
            let dto = ((state["windows"] as? [MCPObject]) ?? []).flatMap { ($0["tabs"] as? [MCPObject]) ?? [] }
                .first { $0["session_id"] as? String == tab.id.uuidString }
            x.check(dto?["content_type"] as? String == kind, "\(kind) 标签：get_state 报的是 \(dto?["content_type"] ?? "（没找到这个标签）")")
            let view = try MCPFacade.shared.currentView(windowId: c.windowId.uuidString)
            e = MCPSchemaCheck.errors(view, against: viewSchema)
            x.check(e.isEmpty, "\(kind) 标签：get_current_view 符合声明的结构" + detail(e))
            x.check(view["content_type"] as? String == kind, "\(kind) 标签：get_current_view 报的是 \(view["content_type"] ?? "nil")")
            let prompt = AgentPanelModel.context(of: c)?.promptText ?? ""
            x.check(!prompt.isEmpty && !prompt.contains("No document is open"), "\(kind) 标签：发给 Agent 的上下文说得出开着什么")
        }
        try? FileManager.default.removeItem(at: png)
    }

    /// 清理方案 P0-14：`DocTabModel.load` 换成空标签 / 文件找不到的两条分支原来都不清 `contentHash`——
    /// 改开笔记后 `reloadOCRState` 拿上一篇的哈希把 OCR 重新开起来、重建水印指纹；文件找不到那条连 OCR 都不重置，上一篇的识别文字留在内存里。
    /// 另开 / 关掉标签，PDF 那扇窗口不挪、不变大小（清理方案第 93 项）。原来自测里看到「另开标签后窗口上移」，
    /// 实测是自测自己把窗口摆到了屏幕可用区外（Dock 底下），AppKit 推回来；标签组本身不动窗口。另开两次、隔开等一会儿再看。
    static func tabsKeepFrame(_ x: SelfTestContext) async throws {
        guard let w = x.c.window, let delegate = AppDelegate.shared else { throw SelfTestFailure("没有窗口") }
        let f0 = w.frame
        for round in 1...2 {
            guard let other = delegate.spawnTab(after: x.c.tabs, select: true) else { throw SelfTestFailure("开不了标签") }
            await x.sleep(0.6)
            x.check(w.frame == f0, "第 \(round) 次另开标签后 PDF 那扇窗口 \(w.frame)（应为 \(f0)）")
            x.check(other.window?.frame == f0, "第 \(round) 次另开的那个标签与它同位置同大小（\(other.window.map { "\($0.frame)" } ?? "无")）")
            x.dismiss(other)
            await x.sleep(0.6)
            x.check(w.frame == f0, "第 \(round) 次关掉标签后 PDF 那扇窗口 \(w.frame)（应为 \(f0)）")
        }
    }

    /// 打开耗时（设置 › 诊断，清理方案 P0-32）：打开一篇，台账里马上有这次的记录，同步那串分段齐，后台到的「笔迹到位」也记上。
    /// 原来要等「可见页的页图与笔迹都画出来」才结账，报这些的视图钩子换成 AppKit 阅读区后没人调，每次都等 30 秒超时才进台账。
    static func openTimings(_ x: SelfTestContext) async throws {
        let tab = x.pdfTab
        let title = x.ws.document(id: x.docId)?.title ?? ""
        let t0 = Date()
        tab.select(nil)
        tab.select(x.docId)
        defer { if tab.docID != x.docId { tab.select(x.docId) } }
        let mine = { OpenStats.records.first { $0.title == title && $0.startedAt >= t0 } }
        let inkArrived = await x.wait(5) { mine()?.marks.contains { $0.name == "笔迹到位" } == true }
        guard let r = mine() else {
            x.check(false, "重新打开后台账里有这次的记录（台账 \(OpenStats.records.count) 条，没有这次的）")
            return
        }
        x.check(inkArrived, "后台读完笔迹记一个里程碑「笔迹到位」（记了：\(r.marks.map(\.name))）")
        let phases = r.phases.map(\.name)
        x.check(["开PDF", "自建目录", "回顾点", "OCR", "会话变更广播"].allSatisfy(phases.contains), "同步装载的分段都在（\(phases)）")
    }

    static func leaveContent(_ x: SelfTestContext) async throws {
        let tab = x.pdfTab
        let s = tab.session
        guard let store = x.ws.store else { throw SelfTestFailure("库没开") }
        if tab.docID != x.docId { tab.select(x.docId) }
        let hash = s.contentHash
        guard !hash.isEmpty else { throw SelfTestFailure("自测那本书没有内容哈希") }
        // 给这本书塞三页 OCR 缓存，让它像「识别过的书」一样一打开就启用 OCR
        let payload = try JSONEncoder().encode(OCRPagePayload(w: 595, h: 842, runs: [TextRun(text: "自测识别的一行", x: 0.1, y: 0.1, w: 0.5, h: 0.03)]))
        let provider = OCRBackend.current.providerID
        for p in 0..<3 { try store.upsertOCRPage(OCRPage(contentHash: hash, page: p, provider: provider, payload: payload, createdAt: Date())) }
        defer {
            try? store.deleteOCRPages(contentHash: hash)
            if tab.docID != x.docId { tab.select(x.docId) }
            s.reloadOCRState()
        }
        func openWithOCR() async throws {
            if tab.docID != x.docId { tab.select(x.docId) } else { s.reloadOCRState() }
            s.enqueueOCR([0, 1, 2])
            guard await x.wait(5, { s.ocrEnabled && !s.ocrRuns.isEmpty }) else { throw SelfTestFailure("有 OCR 缓存的书没自动启用 OCR（前提不成立）") }
        }
        func expectCleared(_ what: String) async {
            await x.sleep(0.5)   // 后台的缓存读 / 水印指纹若还按上一篇跑，这段时间里会回来写
            x.check(s.contentHash.isEmpty, "\(what)：内容哈希清空（还是 \(s.contentHash.prefix(8))…）")
            x.check(!s.ocrEnabled && s.ocrRuns.isEmpty, "\(what)：OCR 关着、没有上一篇的识别文字（开着 \(s.ocrEnabled)，\(s.ocrRuns.count) 页）")
        }

        // ① 换到一本文件找不到的书
        try await openWithOCR()
        let missing = try store.findOrCreate(hash: "selftest-missing-\(UUID().uuidString)", title: "自测-找不到的书", pageCount: 3,
                                             path: "/nonexistent/selftest-missing.pdf").document
        x.ws.reloadDocumentList()
        tab.select(missing.id)
        x.check(tab.missingDoc != nil, "文件找不到：显示重新定位提示")
        await expectCleared("换到文件找不到的书")

        // ② 换回来，再在同一个标签里改开一篇笔记
        try await openWithOCR()
        let note = try x.ws.createNote(title: "自测-换走")
        tab.openMarkdown(note)
        await expectCleared("PDF 标签改开笔记")
    }

    /// 「同一目录共用一个标签」时，那个标签里的笔记存盘失败、还有没落盘的正文，点同目录的另一篇不在它里面换（清理方案 P0-45）：
    /// 原来照换，编辑区一拆，没存上的正文就没了（关窗 / 退出 P0-7 已经会问，换内容这条没拦）。用只读目录造存盘失败。
    static func sharedTabKeepsUnsaved(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let ws = x.ws, fm = FileManager.default
        let a = try ws.createNote(title: "自测共用标签甲"), b = try ws.createNote(title: "自测共用标签乙")
        guard let dir = ws.noteURL(a)?.deletingLastPathComponent() else { throw SelfTestFailure("笔记目录不在") }
        var spawned: [ReaderWindowController] = []
        defer {
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            for c in spawned {
                for e in c.window.map(MarkdownDocView.selfTestEditors) ?? [] { e.flush() }
                x.dismiss(c)
            }
            x.c.tabs.focusWindow()
        }
        let tA = x.c.tabs.openMarkdownShared(a)
        guard let cA = delegate.controller(owning: tA), let winA = cA.window else { throw SelfTestFailure("甲没开出标签") }
        spawned.append(cA)
        var editors: [MarkdownDocView] = []
        _ = await x.wait(3) { editors = MarkdownDocView.selfTestEditors(in: winA).filter { $0.ref == a }; return !editors.isEmpty }
        guard let ed = editors.first else { throw SelfTestFailure("甲的编辑区没出来") }

        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        ed.text = "还没存上的一段"
        ed.flush()
        x.check(ed.hasUnsavedFailure, "目录只读：存盘失败，正文留在编辑区")
        let tB = cA.tabs.openMarkdownShared(b)
        if let cB = delegate.controller(owning: tB) { spawned.append(cB) }
        x.check(tB !== tA, "点同目录的另一篇：另开标签（共用的那个里有没存上的正文，不在它里面换）")
        x.check(tA.noteRef == a, "原来的标签还显示甲（现在显示 \(tA.noteRef?.title ?? "别的")）")
        x.check(tB.noteRef == b, "乙开在新标签里")
        await x.sleep(0.3)
        x.check(ed.window === winA && ed.text == "还没存上的一段", "甲的编辑区还在、没存上的正文还在")

        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        ed.flush()
        x.check(ws.noteBody(a) == "还没存上的一段", "目录能写了：存得上")
    }

    /// 同一个标签里依次换 7 种内容（清理方案 65.2：`DocTabModel` 只存一个 `content`，原来 7 个互斥属性靠每个 `open…` 先 `select(nil)` 维持）。
    /// 每换一次：标签报的内容对；会话里上一种留下的状态清掉（PDF、Markdown 标记、习题范围、画板）；画板上写的离开时落了库。
    static func switchContent(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared, let c = delegate.spawnTab(after: x.c.tabs, select: true) else {
            throw SelfTestFailure("开不了标签")
        }
        defer { x.dismiss(c); x.c.tabs.focusWindow() }
        let ws = x.ws, tab = c.tabs.tab, s = tab.session
        let note = try ws.createNote(title: "自测-换内容-笔记")
        let board = try ws.createBoard(title: "自测-换内容-画板")
        let web = try ws.createWebDoc(title: "自测-换内容-网页", files: ["index.html": Data("<p>自测</p>".utf8)], entry: "index.html")
        guard let noteURL = ws.noteURL(note) else { throw SelfTestFailure("笔记没有文件") }
        let png = noteURL.deletingLastPathComponent().appendingPathComponent("自测-换内容-图片.png")
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        try rep?.representation(using: .png, properties: [:])?.write(to: png)
        defer { try? FileManager.default.removeItem(at: png) }
        let dir = (note.relPath as NSString).deletingLastPathComponent
        let image = NoteRef(sourceID: note.sourceID, relPath: dir.isEmpty ? png.lastPathComponent : dir + "/" + png.lastPathComponent)

        func expect(_ want: TabContent, _ what: String) async {
            await x.sleep(0.2)
            x.check(tab.content == want, "\(what)：标签内容是 \(want.kind)（实际 \(TabContent.kind(of: tab.content))）")
            x.check((s.pdf != nil) == (want.kind == .pdf), "\(what)：只有 PDF 才开着 PDF")
            x.check(s.showsMarkdown == (want.kind == .markdown) && (s.markdownRef != nil) == (want.kind == .markdown),
                    "\(what)：Markdown 标记只在笔记时开着")
            x.check(s.exerciseScopeKey.isEmpty == (want.kind != .exercises), "\(what)：习题范围只在习题时有")
            x.check((s.board != nil) == (want.kind == .board), "\(what)：画板只在画板时装着")
            x.check(tab.rowID == want.rowID, "\(what)：选中键跟着换")
            // 窗格里只有标签要的那一种整页内容（清理方案 65.6：五种共一个槽位）
            let page = c.selfTestPage
            let pageOK: Bool = {
                switch want {
                case .markdown(let r): return (page as? MarkdownDocView)?.ref == r
                case .exercises(let sc): return (page as? ExerciseTabView)?.scope == sc
                case .schedule: return page is ScheduleTabView
                case .web(let id): return (page as? WebDocView)?.webId == id
                case .image(let r): return (page as? ImageTabView)?.ref == r
                case .pdf, .board: return page == nil
                }
            }()
            x.check(pageOK, "\(what)：窗格里的整页内容是 \(page.map { "\(type(of: $0))" } ?? "无")")
            x.check((c.selfTestReaderView != nil) == (want.kind == .pdf), "\(what)：只有 PDF 才有阅读区")
            x.check((c.selfTestScratchPad != nil) == (want.kind == .board), "\(what)：只有画板才铺着那张纸")
        }

        tab.select(x.docId); await expect(.pdf(documentID: x.docId), "开 PDF")
        tab.openMarkdown(note); await expect(.markdown(note), "PDF → 笔记")
        tab.openBoard(board.id); await expect(.board(board.id), "笔记 → 画板")
        // 在画板上写一笔，离开时要落库
        let stroke = InkStroke(page: 0, color: InkColor(r: 0, g: 0, b: 0, a: 1), width: 2, type: .ballpoint,
                               points: [InkPoint(10, 10, 0.5), InkPoint(40, 40, 0.5)], padId: board.id)
        s.scratchStrokes.append(stroke)
        tab.openExercises(.wrong); await expect(.exercises(.wrong), "画板 → 习题")
        let rows = ((try? ws.store?.boardItems(boardId: board.id.uuidString)) ?? []).map(\.id)
        x.check(rows.contains(stroke.id.uuidString), "离开画板时那一笔落了库（库里 \(rows.count) 条）")
        tab.openSchedule(); await expect(.schedule, "习题 → 日程")
        tab.openWebDoc(web.id); await expect(.web(web.id), "日程 → 网页")
        tab.openImage(image); await expect(.image(image), "网页 → 图片")
        tab.select(x.docId); await expect(.pdf(documentID: x.docId), "图片 → PDF")
        tab.select(nil)
        await x.sleep(0.2)
        x.check(tab.content == nil && tab.isEmptyTab && s.pdf == nil, "PDF → 空标签")
    }

    /// 标签组存档再恢复（清理方案 65.3：恢复计划抽成 `TabRestorePlan`，原方案这里是手工验证「多标签退出再开原样恢复」）。
    /// 开 PDF / 笔记 / 画板 / 日程四个标签、存档；收掉另开的三个，在一个新开的空标签里恢复：
    /// 停在的那个（日程）装进这个标签，其余按原顺序排在它左边，内容都对。
    static func tabsRestore(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared, let folder = x.ws.folder else { throw SelfTestFailure("没有 AppDelegate / 工作区") }
        let ws = x.ws
        let note = try ws.createNote(title: "自测-恢复-笔记")
        let board = try ws.createBoard(title: "自测-恢复-画板")
        if x.pdfTab.docID != x.docId { x.pdfTab.select(x.docId) }
        var opened: [ReaderWindowController] = []
        defer { for c in opened { x.dismiss(c) }; x.c.tabs.focusWindow() }
        func spawn(_ fill: (DocTabModel) -> Void) throws {
            guard let host = opened.last?.tabs ?? Optional(x.c.tabs), let c = delegate.spawnTab(after: host, select: true) else {
                throw SelfTestFailure("开不了标签")
            }
            fill(c.tabs.tab)
            opened.append(c)
        }
        try spawn { $0.openMarkdown(note) }
        try spawn { $0.openBoard(board.id) }
        let day = ScheduleDay.adding(-9, to: ScheduleDay.today()) ?? "2026-01-01"   // 日程停在不是今天的一天
        try spawn { $0.openSchedule(focus: ScheduleFocus(day: day)) }
        await x.sleep(0.4)
        let want: [TabContent] = [.pdf(documentID: x.docId), .markdown(note), .board(board.id), .schedule]
        x.c.tabs.persist()
        let rec = UserDefaults.standard.dictionary(forKey: "tabs:" + folder.standardizedFileURL.path) ?? [:]
        let items = ((rec["items"] as? [String]) ?? []).compactMap(TabContent.init(storageKey:))
        x.check(items == want, "存档里是这四个、按标签组顺序（存的是 \(items.map(\.kind.rawValue))）")
        x.check(rec["active"] as? String == TabContent.schedule.storageKey, "存档的停在哪一个 = 日程（存的是 \(rec["active"] ?? "nil")）")
        x.check(rec["scheduleDay"] as? String == day, "存档记着日程停在哪一天（\(rec["scheduleDay"] ?? "nil")，应为 \(day)）")

        // 收掉另开的三个，在新开的空标签里恢复（PDF 那个还开着，恢复出来是另一个标签）
        for c in opened { x.dismiss(c) }
        opened = []
        await x.sleep(0.4)
        UserDefaults.standard.set(rec, forKey: "tabs:" + folder.standardizedFileURL.path)   // 收标签时存档已被改写，放回去
        guard let host = delegate.spawnTab(after: x.c.tabs, select: true) else { throw SelfTestFailure("开不了标签") }
        opened.append(host)
        let before = Set(delegate.readerWindowControllers.map { ObjectIdentifier($0) })
        host.tabs.restoreTabs()
        _ = await x.wait(3) { delegate.readerWindowControllers.count >= before.count + 3 }
        await x.sleep(0.3)
        let restored = delegate.readerWindowControllers.filter { !before.contains(ObjectIdentifier($0)) }
        opened += restored
        x.check(host.tabs.tab.content == .schedule, "停在的那个（日程）装进了这个标签（实际 \(TabContent.kind(of: host.tabs.tab.content))）")
        x.check(host.tabs.tab.scheduleShownDay == day, "日程恢复出来停在上次那一天（\(host.tabs.tab.scheduleShownDay)，应为 \(day)）")
        let group = host.window?.tabGroup?.windows ?? []
        let order = group.compactMap { w in ([host] + restored).first { $0.window === w }?.tabs.tab.content }
        x.check(order == want, "恢复出来的四个按原顺序（\(order.map(\.kind.rawValue))）")

        // 旧存档（没有 scheduleDay 这一项）：照样认，日程停在今天
        for c in opened { x.dismiss(c) }
        opened = []
        await x.sleep(0.4)
        var old = rec
        old.removeValue(forKey: "scheduleDay")
        old["items"] = [TabContent.schedule.storageKey]
        UserDefaults.standard.set(old, forKey: "tabs:" + folder.standardizedFileURL.path)
        guard let host2 = delegate.spawnTab(after: x.c.tabs, select: true) else { throw SelfTestFailure("开不了标签") }
        opened.append(host2)
        host2.tabs.restoreTabs()
        _ = await x.wait(2) { host2.tabs.tab.showsSchedule && !host2.tabs.tab.scheduleShownDay.isEmpty }
        x.check(host2.tabs.tab.showsSchedule && host2.tabs.tab.scheduleShownDay == ScheduleDay.today(),
                "旧存档（没记哪一天）照样恢复出日程、停在今天（\(host2.tabs.tab.scheduleShownDay)）")
    }

    /// 「让某样东西显示出来」只有 `AppDelegate.show` 一份（清理方案 65.4，原来 PDF / 笔记 / 画板 / 网页 / 日程 / 习题各一个变体）：
    /// 7 种内容各显示一次，标签里是它；再显示一次切回同一个标签、不另开；日程带的去处交到标签上。
    static func showContent(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let ws = x.ws
        let note = try ws.createNote(title: "自测-显示-笔记")
        let board = try ws.createBoard(title: "自测-显示-画板")
        let web = try ws.createWebDoc(title: "自测-显示-网页", files: ["index.html": Data("<p>自测</p>".utf8)], entry: "index.html")
        guard let noteURL = ws.noteURL(note) else { throw SelfTestFailure("笔记没有文件") }
        let png = noteURL.deletingLastPathComponent().appendingPathComponent("自测-显示-图片.png")
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        try rep?.representation(using: .png, properties: [:])?.write(to: png)
        defer { try? FileManager.default.removeItem(at: png) }
        let dir = (note.relPath as NSString).deletingLastPathComponent
        let image = NoteRef(sourceID: note.sourceID, relPath: dir.isEmpty ? png.lastPathComponent : dir + "/" + png.lastPathComponent)
        if x.pdfTab.docID != x.docId { x.pdfTab.select(x.docId) }

        var opened: [ReaderWindowController] = []
        defer { for c in opened { x.dismiss(c) }; x.c.tabs.focusWindow() }
        let all: [TabContent] = [.markdown(note), .board(board.id), .exercises(.wrong), .schedule, .web(web.id), .image(image)]
        for content in all {
            let (c, tab) = try delegate.show(content, in: ws, activate: false)
            if c !== x.c { opened.append(c) }
            await x.sleep(0.2)
            x.check(tab.content == content, "显示 \(content.kind.rawValue)：标签里是它（实际 \(TabContent.kind(of: tab.content).rawValue)）")
            x.check(c.tabs.tab === tab, "显示 \(content.kind.rawValue)：返回的窗口装着这个标签")
            let count = delegate.readerWindowControllers.count
            let (c2, again) = try delegate.show(content, in: ws, activate: false)
            x.check(again === tab && c2 === c && delegate.readerWindowControllers.count == count,
                    "再显示 \(content.kind.rawValue)：切回同一个标签，不另开")
        }
        // PDF 已经开在自测那个标签里：切过去，不另开
        let count = delegate.readerWindowControllers.count
        let (pc, pdfTab) = try delegate.show(.pdf(documentID: x.docId), in: ws, activate: false)
        x.check(pdfTab === x.pdfTab && pc === x.c && delegate.readerWindowControllers.count == count, "显示开着的 PDF：切到它那个标签")
        // 日程带去处
        let (_, sched) = try delegate.showSchedule(focus: ScheduleFocus(day: "2026-12-31", itemId: nil), in: ws, activate: false)
        await x.sleep(0.3)
        x.check(sched.showsSchedule && (sched.scheduleShownDay == "2026-12-31" || sched.scheduleFocus.take()?.day == "2026-12-31"),
                "日程带的去处交到了标签上（或日程页已经取走、停在那一天）")
        // 网页带页面路径（清理方案 67.3：原来写本机记忆 + 发工作区事件认领）：开着就当场跳；还没视图就记在标签上、建的时候按它开
        let pages = ["index.html": Data("<p>首页</p>".utf8), "b.html": Data("<p>第二页</p>".utf8)]
        let web2 = try ws.createWebDoc(title: "自测-显示-网页2", files: pages, entry: "index.html")
        let (wc, _) = try delegate.showWebPage(web2.id, path: nil, in: ws, activate: false)
        if wc !== x.c, !opened.contains(where: { $0 === wc }) { opened.append(wc) }
        let shownPath = { (wc.selfTestPage as? WebDocView)?.selfTestURLPath }
        _ = await x.wait(3) { shownPath() == "/index.html" }
        x.check(shownPath() == "/index.html", "网页不带路径：停在入口（\(shownPath() ?? "无")）")
        try delegate.showWebPage(web2.id, path: "b.html", in: ws, activate: false)
        var ok = await x.wait(3) { shownPath() == "/b.html" }
        x.check(ok, "网页开着时带路径：当场跳过去（\(shownPath() ?? "无")）")
        let web3 = try ws.createWebDoc(title: "自测-显示-网页3", files: pages, entry: "index.html")
        let (wc3, tab3) = try delegate.showWebPage(web3.id, path: "b.html", in: ws, activate: false)
        if wc3 !== x.c, !opened.contains(where: { $0 === wc3 }) { opened.append(wc3) }
        ok = await x.wait(3) { (wc3.selfTestPage as? WebDocView)?.selfTestURLPath == "/b.html" }
        x.check(ok && tab3.pendingWebTarget == nil, "网页还没视图时带路径：建视图时按它开、标签上的记录用掉了")
    }

    /// 改设置，界面跟着变（清理方案 66.2：原来十来处监听整个偏好通知，改成 `Prefs.changes` 按键订阅后，
    /// 订错键 = 改了没反应）。夜间模式 → 阅读区与工具栏按钮；平滑滚动跟随 → 阅读区。最后恢复原值。
    static func prefsFollow(_ x: SelfTestContext) async throws {
        guard let reader = x.c.selfTestReaderView, let win = x.c.window else { throw SelfTestFailure("没有阅读区 / 窗口") }
        let d = UserDefaults.standard
        let keys = [NightMode.key, ReaderPaneController.scrollInterpKey]
        let saved = keys.map { d.object(forKey: $0) }
        defer {
            for (k, v) in zip(keys, saved) { if let v { d.set(v, forKey: k) } else { d.removeObject(forKey: k) } }
        }
        let nightButton = { (win.toolbar?.items.first { $0.itemIdentifier == NSToolbarItem.Identifier("doc.night") }?.view as? NSButton)?.state }

        let night0 = d.bool(forKey: NightMode.key)
        d.set(!night0, forKey: NightMode.key)
        _ = await x.wait(2) { reader.nightLive == !night0 }
        x.check(reader.nightLive == !night0, "夜间模式切换：阅读区跟着换（\(reader.nightLive)）")
        x.check(nightButton() == (!night0 ? .on : .off), "夜间模式切换：工具栏按钮跟着换")
        d.set(night0, forKey: NightMode.key)
        _ = await x.wait(2) { reader.nightLive == night0 }
        x.check(reader.nightLive == night0, "切回来：阅读区跟着换回")

        let interp0 = d.object(forKey: ReaderPaneController.scrollInterpKey) as? Bool ?? true
        d.set(!interp0, forKey: ReaderPaneController.scrollInterpKey)
        _ = await x.wait(2) { reader.interpEnabled == !interp0 }
        x.check(reader.interpEnabled == !interp0, "平滑滚动跟随切换：阅读区跟着换（\(reader.interpEnabled)）")
        d.set(interp0, forKey: ReaderPaneController.scrollInterpKey)
        _ = await x.wait(2) { reader.interpEnabled == interp0 }

        // 「始终显示标签页栏」不在这里查：它在窗口第一次成为前台窗口时才生效（`applyTabBarPreferenceOnce`），
        // 自测副本在后台跑、不抢前台，窗口从不成为前台窗口（换回旧的整包监听实测也一样不动）。
    }

    /// 平板的上行请求直接交给它跟随的那个标签（清理方案 66.3：原来放一个请求、每扇窗口 / 每个标签各自比会话 id 认领）：
    /// 切画板模式、新建画板、打开画板、打开一篇还没开的文档；外加链接要展开的笔记气泡（`PendingEvent`）送到阅读区、Inspector 的「编辑」交给本窗口的阅读区。
    static func padRequests(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let app = x.app, ws = x.ws, tab = x.pdfTab, s = tab.session
        if tab.docID != x.docId { tab.select(x.docId) }
        let pinned0 = app.padSelectedSessionID
        let before = Set(delegate.readerWindowControllers.map { ObjectIdentifier($0) })
        defer {
            app.padSelectedSessionID = pinned0
            for c in delegate.readerWindowControllers where !before.contains(ObjectIdentifier(c)) { x.dismiss(c) }
            if s.canvasMode { tab.setCanvasMode(false) }
            x.c.tabs.focusWindow()
        }
        app.padSelectedSessionID = tab.id

        // 切画板模式：只动它跟随的那个标签
        app.applyPadCanvas(true, session: s)
        x.check(s.canvasMode, "平板请求切画板模式：它跟随的那个标签切过去了")
        app.applyPadCanvas(false, session: s)
        x.check(!s.canvasMode, "平板请求关画板模式：切回来了")

        // 新建画板：开在它跟随的那扇窗口的标签组里，平板跟过去
        let boards0 = Set(ws.boards.map(\.id))
        app.applyBoardAdd([:])
        await x.sleep(0.3)
        let made = ws.boards.first { !boards0.contains($0.id) }
        x.check(made != nil, "平板请求新建画板：库里多了一篇")
        let boardTab = delegate.readerWindowControllers.first { $0.tabs.tab.boardID == made?.id }?.tabs.tab
        x.check(boardTab != nil, "新建的画板开在了标签里")
        x.check(boardTab.map { app.padSelectedSessionID == $0.id } ?? false, "平板跟到了那个画板标签")

        // 打开画板：已经开着 → 切过去，不另开
        if let made {
            app.padSelectedSessionID = tab.id
            let count = delegate.readerWindowControllers.count
            app.applyBoardOpen(["id": made.id.uuidString])
            await x.sleep(0.2)
            x.check(delegate.readerWindowControllers.count == count, "平板请求打开已开着的画板：切过去，不另开")
        }

        // 打开一篇还没开的文档：在它跟随的那扇窗口的标签组里开
        guard let store = ws.store else { throw SelfTestFailure("库没开") }
        let other = try store.findOrCreate(hash: "selftest-pad-open-\(UUID().uuidString)", title: "自测-平板打开", pageCount: 3,
                                           path: "/nonexistent/selftest-pad-open.pdf").document
        ws.reloadDocumentList()
        app.padSelectedSessionID = tab.id
        app.openPadDoc(other.id)
        await x.sleep(0.3)
        x.check(delegate.readerWindowControllers.contains { $0.tabs.tab.docID == other.id }, "平板请求打开还没开的文档：开了一个标签装它")

        // 链接要展开的笔记气泡：阅读区在就当场送到
        guard let reader = x.c.selfTestReaderView else { throw SelfTestFailure("没有阅读区") }
        let noteId = UUID()
        s.revealNote.send(noteId)
        x.check(reader.expandedNotes.contains(noteId), "链接要展开的笔记气泡：阅读区当场收到")
        reader.expandedNotes.remove(noteId)

        // Inspector 里点一条批注的「编辑」：同一扇窗口的阅读区弹出编辑 sheet（原来发全局通知、各窗口比会话 id 认领）
        guard let win = x.c.window else { throw SelfTestFailure("没有窗口") }
        let note = TextNote(page: 0, anchor: CGRect(x: 0.1, y: 0.1, width: 0.1, height: 0.02), quote: "", text: "自测-编辑", rects: [])
        s.textNotes.append(note)
        defer { s.textNotes.removeAll { $0.id == note.id } }
        x.c.selfTestInspector.onNoteCommand(.editText, note.id)
        _ = await x.wait(2) { win.attachedSheet != nil }
        x.check(win.attachedSheet != nil, "Inspector 点「编辑」：本窗口的阅读区弹出批注编辑")
        if let sheet = win.attachedSheet { win.endSheet(sheet) }
        await x.sleep(0.2)
    }

    /// 工作区登记表只管「路径 → 实例」，哪些窗口在显示它问 `readers`（清理方案 66.10，原来另有三张按窗口记的表）：
    /// 开着窗口 = 有窗口；另开一个标签再关掉，还有窗口开着时不关库、登记表里还是这个实例。
    static func registryWindows(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared, let folder = x.ws.folder else { throw SelfTestFailure("没有 AppDelegate / 工作区") }
        let reg = WorkspaceRegistry.shared
        x.check(reg.hasWindow(forWorkspace: folder), "开着窗口：登记表说有窗口")
        guard let other = delegate.spawnTab(after: x.c.tabs, select: true) else { throw SelfTestFailure("开不了标签") }
        await x.sleep(0.3)
        x.check(x.ws.readers.all.count >= 2, "另开一个标签：这个工作区的窗口多了一扇")
        x.dismiss(other)
        await x.sleep(0.4)
        x.check(x.ws.store != nil, "关掉其中一扇：还有窗口开着，库没关")
        x.check(reg.openManager(at: folder) === x.ws, "登记表里还是这个实例")
        x.check(reg.hasWindow(forWorkspace: folder), "还有窗口：登记表说有窗口")
        x.c.tabs.focusWindow()
    }

    /// 「最近的工作区」里点了一个已经不在的：从最近列表移掉，在本窗口当场弹提示（清理方案 67.2，原来由各窗口的侧栏认领）。
    static func missingRecent(_ x: SelfTestContext) async throws {
        guard let win = x.c.window else { throw SelfTestFailure("没有窗口") }
        let gone = FileManager.default.temporaryDirectory.appendingPathComponent("自测-不存在-\(UUID().uuidString).unrd")
        WorkspaceRegistry.shared.rememberRecent(gone)
        x.check(WorkspaceRegistry.shared.recents.contains { $0.sourcePath == gone.path }, "先记进最近列表")
        x.c.openRecentWorkspace(gone)
        _ = await x.wait(2) { win.attachedSheet != nil }
        x.check(win.attachedSheet != nil, "本窗口当场弹了提示")
        x.check(!WorkspaceRegistry.shared.recents.contains { $0.sourcePath == gone.path }, "从最近列表移掉了")
        if let sheet = win.attachedSheet { win.endSheet(sheet) }
        _ = await x.wait(2) { win.attachedSheet == nil }
    }

    /// 工作区一级的事只做一次（清理方案第 69 项）：开着三个标签（各露过一次面，侧栏都装上了），
    /// 插拔盘时「书在不在这台电脑上」只重算一次（原来每扇的侧栏各算一遍）；同步要确认删除时只弹一个确认框、
    /// 弹在眼下在用的那扇（原来每扇各订、先到先得，弹在最先开的那扇）。
    static func workspaceOnce(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        var extra: [ReaderWindowController] = []
        defer { for c in extra { x.dismiss(c) } }
        for _ in 0..<2 {
            guard let c = delegate.spawnTab(after: x.c.tabs, select: true) else { continue }
            extra.append(c)
            c.tabs.focusWindow()
            await x.sleep(0.4)
        }
        x.check(extra.count == 2 && extra.allSatisfy { $0.selfTestSidebar?.isViewLoaded == true }, "另开两个标签，侧栏都装上了")
        await x.sleep(0.3)
        _ = Probe.take()
        NotificationCenter.default.post(name: .volumeDidMount, object: nil)
        await x.sleep(0.4)
        NotificationCenter.default.post(name: .volumeDidUnmount, object: nil)
        await x.sleep(0.4)
        let c = Probe.take()
        x.check(c[.wsLocalFileFlags] == 2, "开着 \(1 + extra.count) 个标签，插一次、拔一次盘：重算书在不在本机 \(c[.wsLocalFileFlags]) 次（应为 2）")
        // 同步卡在「删得太多要确认」：只弹一个确认框，弹在眼下在用的那扇（最后露面的那个新标签，不是先开的那扇）
        if let folder = x.ws.folder, let front = x.ws.readers.preferred {
            let sync = ServerSyncCoordinator.shared
            let k = WorkspaceRegistry.key(folder)
            let changes = (0...SyncDeleteGuard.maxRows).map { SyncWire.RowChange(table: "note", rowId: "selftest-\($0)", op: .delete) }
            guard let excess = SyncDeleteGuard.excess(in: changes, baseCounts: [:]) else { throw SelfTestFailure("造不出一批要确认的删除") }
            defer { sync.pendingDeletes[k] = nil; sync.promptedDeletes[k] = nil; sync.status[k] = nil }
            sync.pendingDeletes[k] = excess
            sync.status[k] = .needsConfirm(excess.total)
            let all = x.ws.readers.all
            _ = await x.wait(2) { all.contains { $0.window?.attachedSheet != nil } }
            await x.sleep(0.3)
            let shown = all.filter { $0.window?.attachedSheet != nil }
            x.check(front !== x.c && shown.count == 1 && shown.first === front,
                    "要确认删除：\(all.count) 扇窗口里弹了 \(shown.count) 个确认框，弹在眼下在用的那扇：\(shown.first === front)")
            for w in shown.compactMap(\.window) { if let sheet = w.attachedSheet { w.endSheet(sheet) } }
            _ = await x.wait(2) { all.allSatisfy { $0.window?.attachedSheet == nil } }
        }
        x.c.tabs.focusWindow()
        await x.sleep(0.3)
    }
}
#endif
