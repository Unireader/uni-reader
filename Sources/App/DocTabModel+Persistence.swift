import Combine
import Foundation
import PDFKit
import UniCore
import UniStore
import UniSync

/// 写库：手写笔迹、笔迹图层、文字批注 / 高亮 / 图片笔记 / 书签、草稿纸（清理方案 T18 / AS C 从 DocTabModel 拆出）。
extension DocTabModel {
    // MARK: - 手写笔迹持久化（note kind=2）

    /// 加载文档时清空内存笔迹与对账集（无文档 / 路径失效时用）。
    func clearInk() {
        session.documentId = nil
        resetInkState()
    }

    /// 换文档：笔迹归零。**不在这里读库**——第一批窗口由 `load()` 读到进度页之后 `ensureInkWindow` 装
    /// （`INK-PAGING-PLAN.md §4.2`：首窗 = 进度页 ± pad，不必等首帧）。
    func resetInk(documentId id: String) {
        session.documentId = id
        resetInkState()
    }

    private func resetInkState() {
        session.strokes = []
        session.liveStroke = nil
        session.persistedStrokes.clear()
        session.inkLoadGeneration += 1   // 在途的后台读库/解码作废
        session.inkLoadedPages = []
        session.inkLoadingPages = []
        session.inkOverflowSeed = 0
    }

    /// 笔迹**按页窗口**装载与淘汰（`InkWindow`，`INK-PAGING-PLAN.md §4`）。阅读区每次 settle 报一次实化范围
    /// （`session.inkWindowRequests`），开文档由 `load()` 用进度页调第一次：
    /// - 装：`realized ± pad` 里还没有的页，**后台**读库（`LibraryStore.inkRows(pages:)`，走页索引）+ 并行解码，
    ///   回主线程按 `inkLoadGeneration` 核对后并入（`InkWindow.merge`：期间新画的排在库批后面）；
    /// - 卸：`realized ± keep` 之外、撤销栈没钉住、且已全部落库的页，同步摘掉，一次 `strokes` 赋值。
    /// 🔴 **读库 + 解码都在后台**（2026-09-10 用户定：「先展示窗口和 PDF 内容，笔迹异步处理好后再显示」）：
    /// `SQLiteDB` 一条语句一把锁，后台线程用主线程那条连接是既有做法（离线镜像早就这么干）。
    /// 主线程只剩置位；账本记里程碑 `笔迹到位`（读库 / 解码各记各的毫秒）。
    func ensureInkWindow(realized: ClosedRange<Int>) {
        guard let id = session.documentId, let pageCount = session.pdf?.pageCount, pageCount > 0,
              let store = workspace.store else { return }
        evictInk(outside: InkWindow.keepRange(realized: realized, pageCount: pageCount))
        let want = InkWindow.want(realized: realized, pageCount: pageCount)
        let segments = InkWindow.missing(want: want, loaded: session.inkLoadedPages, inFlight: session.inkLoadingPages)
        guard !segments.isEmpty else { return }
        let pages = Set(segments.flatMap { Array($0) })
        session.inkLoadingPages.formUnion(pages)
        let gen = session.inkLoadGeneration
        let firstBatch = session.inkLoadedPages.isEmpty   // 第一批顺便把全篇页边溢出首值算出来
        let t0 = CFAbsoluteTimeGetCurrent()
        Task.detached(priority: .userInitiated) { [weak self] in
            var rows: [LibInkRow] = []
            for seg in segments {   // 段按页升序，拼起来仍是「页 → 落库时间」序 = 绘制叠放序
                rows += (try? store.inkRows(documentId: id, kind: InkStroke.noteKind, pages: seg)) ?? []
            }
            let extent = firstBatch ? ((try? store.inkXExtent(documentId: id)) ?? nil) : nil
            let t1 = CFAbsoluteTimeGetCurrent()
            let loaded = InkStroke.decodeAll(rows)
            let t2 = CFAbsoluteTimeGetCurrent()
            await MainActor.run { [weak self] in
                guard let self, !self.closed,
                      self.session.inkLoadGeneration == gen, self.session.documentId == id else { return }
                self.session.inkLoadingPages.subtract(pages)
                if let extent {
                    self.session.inkOverflowSeed = max(self.session.inkOverflowSeed, 0, -extent.minX, extent.maxX - 1)
                }
                self.applyInkBatch(loaded, pages: pages, documentId: id,
                                   detail: "p\(want.lowerBound + 1)–\(want.upperBound + 1) 后台读库 \(Int(((t1 - t0) * 1000).rounded()))ms + 解码 \(Int(((t2 - t1) * 1000).rounded()))ms")
            }
        }
    }

    /// 一批页读完 → 并入内存、入对账集、补建缺失图层、回传平板。
    /// 一笔没有也走到这里（记下这几页已装），只是不必再向平板推一遍。
    private func applyInkBatch(_ loaded: [InkStroke], pages: Set<Int>, documentId id: String, detail: String) {
        let (merged, added) = InkWindow.merge(existing: session.strokes, loaded: loaded, pages: pages)
        for s in added { session.persistedStrokes[s.id] = s }   // 库里读来的 = 已落库；对账别把它们当新增再写一遍
        session.inkLoadedPages.formUnion(pages)
        session.strokes = merged
        ensureInkLayers(documentId: id)   // 自愈：这批笔迹引用了不存在的图层就补建（孤儿层随滚动逐步补齐）
        session.openTrace?.mark("笔迹到位", "\(added.count)笔 \(detail)")
    }

    /// 淘汰保留区间之外、没被撤销栈钉住（`InkUndoStack.referencedPages`）、且已全部落库的页。
    /// `strokes` 与 `persistedStrokes` **在同一同步块里**一起改：紧随其后的 `persistInk` 才不会把它们
    /// 当成「已擦除」去删库。
    private func evictInk(outside keep: ClosedRange<Int>) {
        var pages = InkWindow.evictable(loaded: session.inkLoadedPages, keep: keep,
                                        pinned: session.inkUndo.referencedPages)
        guard !pages.isEmpty else { return }
        pages = pages.filter { InkWindow.fullyPersisted(page: $0, strokes: session.strokes, persisted: session.persistedStrokes.saved) }
        guard !pages.isEmpty else { return }
        let (kept, removed) = InkWindow.evict(from: session.strokes, pages: pages)
        for sid in removed { session.persistedStrokes[sid] = nil }
        session.inkLoadedPages.subtract(pages)
        session.strokes = kept
    }

    /// 「这一页现在就要在内存里」（平板对某页擦除/框选/粘贴前、检查器删整页前）：不在窗口里就**同步**
    /// 读这一页——十几行、几毫秒。后台若恰好也在读它，回来时 `InkWindow.merge` 按 id 去重，等价。
    func ensureInkPageLoaded(_ page: Int) {
        guard let id = session.documentId, let store = workspace.store,
              !session.inkLoadedPages.contains(page) else { return }
        let rows = (try? store.inkRows(documentId: id, kind: InkStroke.noteKind, pages: page...page)) ?? []
        session.inkLoadingPages.remove(page)
        applyInkBatch(rows.compactMap(InkStroke.init(row:)), pages: [page], documentId: id, detail: "p\(page + 1) 同步补读")
    }

    /// 内存笔画 ↔ 库对账：新增或内容变更的 → upsert；曾落库而现已无的（擦除）→ delete。
    /// 用值快照比较（仿 `persistTextNotes`）：同 id 内容变更（框选移动）也识别为“变更”并 upsert——
    /// 旧版只对账 id 集合，移动笔迹后 id 不变、内容变，会被漏写。
    func persistInk() {
        guard let id = session.documentId else { return }
        let t0 = CFAbsoluteTimeGetCurrent()
        let current = session.strokes
        let diff = session.persistedStrokes.diff(current)
        let upserts = diff.changed.count, deletes = diff.gone.count
        // 收一笔 / 擦掉一笔 / 框选移动 / 粘贴：都是一个事务（一次提交）；没写成的留在差异里、下次再写
        if !diff.isEmpty {
            let ws = workspace
            commitBatch(&session.persistedStrokes, diff, what: "笔迹") {
                try ws.saveInkBatch(documentId: id, upserts: diff.changed, deletes: diff.goneIDs)
            }
        }
        // 自测：对账 + 写库一共花了多少（微秒）、写了几条
        Probe.elapsed(.persistInk, since: t0)
        Probe.hit(.persistInkRows, diff.count)
        // 每收一笔主线程要花的账（`DiagLog.pad`，默认关；开关见 UniReaderApp.swift）。
        // 三段各自的量纲不同，要分开看：
        // - **派发**＝ `strokes` 变了到这里开跑（现在是 Combine 订阅跳一拍，见 `on()`）；
        // - **对账**＝ 本函数自身：逐条整值比较（比的是全部点）+ 重建整张 id→笔迹 快照；
        // 后者是 O(笔迹数 × 点数)、每收一笔跑一遍，写久了的文档就是它在吃主线程。
        if session.lastInkEndAt > 0 {
            let dispatch = t0 - session.lastInkEndAt
            let reconcile = CFAbsoluteTimeGetCurrent() - t0
            // 字符串（含那个数点数的 reduce）在 `DiagLog.pad` 的 @autoclosure 里，关着的时候一行都不跑
            DiagLog.pad("收笔对账 \(current.count)条/\(current.reduce(0) { $0 + $1.points.count })点："
                + "派发 \(DiagLog.ms(dispatch))，对账 \(DiagLog.ms(reconcile))（写 \(upserts) 删 \(deletes)）")
            session.lastInkEndAt = 0   // 只量收笔那一次；擦除/框选也会进来，别混进同一条读数
        }
    }

    // MARK: - 笔迹图层持久化（ink_layer 表，v7）

    /// 加载文档时清空内存图层与对账集（无文档 / 路径失效时用）。
    func clearInkLayers() {
        AnnotationTracks.inkLayers.clear(session)
        session.activeLayerID = nil
    }

    /// 恢复该文档已落库的图层到内存（按 sortOrder）。**必须在 `loadInk` 之后调用**：
    /// 自愈逻辑要看 `session.strokes` 里实际出现过哪些 `layerId`。老文档（升级前落库、
    /// 尚无 `ink_layer` 行）或笔迹引用了缺失图层（如合并文档留下的孤儿层）时，
    /// 为每个缺失 id 各补建一条图层并立即落库——否则那些笔迹在图层面板里无处可归、
    /// 也无法被可见性开关命中，页面上会“凭空”多出/少掉一批笔迹。
    func loadInkLayers(documentId id: String) {
        let loaded = AnnotationTracks.inkLayers.load(session, from: workspace, documentId: id)
        session.activeLayerID = loaded.first?.id
        ensureInkLayers(documentId: id)
    }

    /// 图层自愈：笔迹引用了不存在的图层 → 逐个补建；一层都没有 → 建默认层。补建的只放进 `inkLayers`，
    /// 由对账（`persistInkLayers`）写库——没写成的留在差异里下次再写（清理方案 P0-3），不在这里另写一遍。
    /// 两处调：`loadInkLayers`（此时笔迹多半还在后台解码，只兜得住「一层都没有」）与
    /// `applyLoadedInk`（笔迹到齐，缺失引用这时才看得见）。幂等：没缺的什么都不做。
    private func ensureInkLayers(documentId id: String) {
        var layers = session.inkLayers
        let knownIDs = Set(layers.map(\.id))
        var missing = Set(session.strokes.map(\.layerId)).subtracting(knownIDs)
        if layers.isEmpty { missing.insert(InkLayer.defaultID) }   // 全新/老文档兜底建第一层
        guard !missing.isEmpty else { return }
        var nextOrder = (layers.map(\.sortOrder).max() ?? -1) + 1
        for missingID in missing.sorted(by: { $0.uuidString < $1.uuidString }) {
            let name = String(format: L("Layer %d"), nextOrder + 1)
            let layer = InkLayer(id: missingID, name: name,
                                 colorKey: InkLayer.rotatingColorKey(existingCount: layers.count),
                                 sortOrder: nextOrder, visible: true)
            layers.append(layer)
            nextOrder += 1
        }
        layers.sort { $0.sortOrder < $1.sortOrder }
        session.inkLayers = layers
        if session.activeLayerID == nil { session.activeLayerID = layers.first?.id }
    }

    /// 一类标注的内存 ↔ 库对账（文字批注 / 高亮 / 图片笔记 / 书签 / 图层，`AnnotationTrack`）：新加 / 变了的写，没了的删。
    func persist<Item>(_ track: AnnotationTrack<Item>) {
        guard let id = session.documentId else { return }
        track.persist(session, to: workspace, documentId: id)
    }

    // MARK: - 文字批注 / 高亮 / 图片笔记 / 书签（note kind 0 / 3 / 6 / 5）
    // 清空 / 装载 / 对账 / 收远端都在 `AnnotationTrack`（一类一行，见 `AnnotationTracks`）；这里只剩书签装载时的打点。

    func loadBookmarks(documentId id: String) {
        let loaded = AnnotationTracks.bookmarks.load(session, from: workspace, documentId: id)
        // 打点（`touch ~/Library/Logs/UniReader-ws.log` 才写盘）：页右缘那枚旗标只画在**书签自己
        // 那一页**上，所以「看不到」时第一件要分清的事就是「库里有没有、在第几页」。
        if !loaded.isEmpty {
            DiagLog.ws("书签装载 \(loaded.count) 枚，页码 \(loaded.map { $0.page + 1 })")
        }
    }

    // MARK: - 草稿纸持久化（scratch_pad 表 + note kind=4，v8）

    /// 恢复该文档已落库的草稿纸与纸上笔迹。**默认一张都不打开**——草稿纸是覆盖层，
    /// 开着文档就弹一张纸盖住正文不是用户要的语义（要看哪张走图钉/侧栏列表）。
    func loadScratch(documentId id: String) {
        session.openPadID = nil
        session.scratchLive = nil
        let pads = workspace.scratchPads(documentId: id)
        session.persistedScratchPads.load(pads)
        session.persistedScratchStrokes.clear()
        session.scratchPads = pads
        session.scratchStrokes = []
        // 纸上笔迹（kind=4）在后台读 + 解码（账本 `草稿纸 29ms` 全是它）：同页内笔迹一个套路——
        // 代次核对、期间新画的排在库批之后、库批入对账集。开文档时纸默认不开，几乎不会撞上。
        guard let store = workspace.store else { return }
        let gen = session.inkLoadGeneration
        let t0 = CFAbsoluteTimeGetCurrent()
        Task.detached(priority: .userInitiated) { [weak self] in
            let rows = (try? store.inkRows(documentId: id, kind: InkStroke.scratchNoteKind)) ?? []
            let loaded = InkStroke.decodeAll(rows)
            let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
            await MainActor.run { [weak self] in
                guard let self, !self.closed,
                      self.session.inkLoadGeneration == gen, self.session.documentId == id else { return }
                let existing = self.session.scratchStrokes
                let existingIDs = Set(existing.map(\.id))
                let added = loaded.filter { !existingIDs.contains($0.id) }
                for s in added { self.session.persistedScratchStrokes[s.id] = s }
                if !added.isEmpty { self.session.scratchStrokes = added + existing }   // @Published → 对账 + 平板广播
                self.session.openTrace?.mark("草稿纸笔迹到位", "\(added.count)笔 后台 \(Int(ms.rounded()))ms")
            }
        }
    }

    /// 内存草稿纸 ↔ 库对账：新增/改名/改底色 upsert；已删除的 delete（纸上笔迹由下面那个函数
    /// 一并对账掉——删纸时调用方要同时把它的笔迹从 `scratchStrokes` 里摘掉）。
    func persistScratchPads() {
        if session.isBoard { session.persistBoardRow(workspace); return }   // 画板：那张「纸」就是画板本身
        guard let id = session.documentId else { return }
        let current = session.scratchPads, ws = workspace
        logPersistFailure("草稿纸", session.persistedScratchPads.write(current,
            upsert: { try ws.saveScratchPad(documentId: id, $0) },
            delete: { gone, _ in try ws.deleteScratchPad(id: gone) }))
    }

    /// 内存草稿纸笔迹 ↔ 库对账（与 `persistInk` 同套路，只是走 kind=4）。
    func persistScratchStrokes() {
        if session.isBoard { session.persistBoardStrokes(workspace); return }   // 画板：写 board_item kind=1
        guard let id = session.documentId else { return }
        let diff = session.persistedScratchStrokes.diff(session.scratchStrokes)
        guard !diff.isEmpty else { return }
        let ws = workspace
        commitBatch(&session.persistedScratchStrokes, diff, what: "草稿纸笔迹") {
            try ws.saveInkBatch(documentId: id, upserts: diff.changed, deletes: diff.goneIDs)
        }
    }
}
