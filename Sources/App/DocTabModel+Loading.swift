import Combine
import Foundation
import PDFKit
import UniCore
import UniStore
import UniSync

/// 懒装载与「开着的时候文件被换了内容」（`SERVER-MODE-PLAN.md §13.13`；清理方案 T18 / AS C 从 DocTabModel 拆出）。
extension DocTabModel {
    // MARK: - 懒装载

    /// 记下这个标签要开哪篇，但**先不装**（见 `staged`）。冷启动恢复标签组用。
    ///
    /// 标签栏照常显示书名——`tabTitle` 本来就会退回库里的文档名，不依赖已加载的会话。
    /// 「打开集」也照常登记：它管的是「这个窗口开着哪几篇」，与装没装无关（下次启动仍要恢复它）。
    func stage(_ id: String) {
        guard docID != id else { return }
        content = .pdf(documentID: id)
        staged = true
        // 书名先填上：平板那份会话列表（`AppModel` 的 `docs` 广播）读的是 `session.title`，
        // 不填的话后台标签在平板上会显示成「未命名」。纯展示字段，装载时照常被 `load` 覆盖。
        session.title = workspace.document(id: id)?.title ?? ""
    }

    /// 真正装载（切到这个标签时调）。已经装过、或本来就没 stage 过 → 空操作。
    func realize() {
        if staged, let bid = boardID { realizeBoard(bid); return }
        guard staged, let id = docID else { return }
        // `select` 按「id 没变就早退」设计，这里先把 `docID` 抹掉，让它把这次当成「从空态开一篇」。
        // 同一轮同步跑完，界面看不到中间那一下。
        content = nil
        select(id)
    }

    func load(_ id: String?) {
        resetForNewDocument()
        guard let id, let doc = workspace.document(id: id) else {
            missingDoc = nil
            resetContent()
            return
        }
        let trace = session.openTrace
        let target = workspace.openTarget(documentId: id)
        let opened = target.flatMap { t in trace.phase("开PDF") { PDFDocument(url: URL(fileURLWithPath: t.path)) } }
        guard let target, let pdf = opened else {
            trace?.mark(target == nil ? "文件路径失效" : "PDF 打不开")
            resetContent()
            missingDoc = doc                       // 所有路径失效 → 显示重定位提示
            return
        }
        missingDoc = nil
        session.pdf = pdf
        session.title = doc.title
        session.contentHash = target.hash
        // 扫描页对齐（`SCAN-ALIGN-PLAN.md`）：**必须赶在一切出图 / 布局 / 平板广播之前**——它决定了「页面」长什么样
        session.scanAlign = workspace.scanAlign(contentHash: target.hash, pageCount: pdf.pageCount)
        session.pdfTOC = []; session.customTOC = []; session.tocShowsPDF = false; session.reviewMarks = []; session.toc = []

        loadDocumentState(documentId: id, path: target.path, trace: trace)
        let page = restoreProgress(documentId: id, title: doc.title, pageCount: pdf.pageCount, trace: trace)
        // 只有活动标签才抢平板跟随（后台标签装载时不许动，见 `isActive` 注释）。
        trace.phase("平板广播") {
            if isActive { app.setActive(session) }
            app.sessionChanged(session)
        }
        trace?.mark("装载完成", "\(pdf.pageCount)页 → p\(page + 1)")
        openedFile = (target.path, Self.modificationDate(target.path))
        changedWhileOpen = false
        verifyContentHash(documentId: id, openedPath: target.path, storedHash: target.hash)
    }


    /// 换文档：查找命中、跳转历史、选区镜像、撤销链、布局缓存都作废；缩放 / 对齐 / 画板模式先回默认，成功装载再按库覆盖。
    private func resetForNewDocument() {
        session.clearSearch()   // 换文档：旧文档的查找命中/高亮不应带过去
        session.clearJumps()    // 跳转历史按文档分（`JumpHistory`）：换文档 = 换一条新轨迹
        session.currentSelection = nil   // MCP 的选区镜像也跟着清（阅读区的选区状态随后会自己清）
        // 换文档 = 撤销链作废：栈里存的是**上一篇**那些条目的增量，套到新文档上就是凭空造笔迹。
        session.inkUndo.reset()
        session.scratchUndo.reset()
        session.store = workspace.store   // OCR 缓存读写用（仅主线程）
        session.attachOCRJobs(workspace.ocrJobs)   // 识别交给工作区的后台 OCR（标签关了照跑）
        session.restoreZoom = 1; session.readZoom = 1   // 默认 fit-width；成功路径按库覆盖
        session.restoreHFrac = 0; session.readHFrac = 0
        // 换文档 = 上一篇的布局缓存作废
        session.cachedLayout = nil
        session.scanAlign = nil                         // 扫描页对齐按内容记，下面拿到内容哈希后按库覆盖
        session.canvasMode = false                      // 画板模式逐文档记，同上按库覆盖
    }

    /// 目录、回顾点、OCR、笔迹与图层、笔记类型、各类标注、草稿纸：按库恢复（各段在开文档账本上记耗时与条数）。
    private func loadDocumentState(documentId id: String, path: String, trace: OpenTrace?) {
        trace.phase("自建目录") { loadCustomTOC(documentId: id) }   // 自建目录先到（PDF 目录在后台解析，到了再按优先级合）
        trace.phase("回顾点") { loadReviewMarks(documentId: id) }
        buildTOC(documentId: id, path: path)   // 目录在后台建（账本记里程碑「目录到位」），先空着
        trace.phase("OCR") { session.reloadOCRState() }   // 换文档重置 OCR；该内容已有缓存则自动启用
        resetInk(documentId: id)                   // 笔迹归零；首窗在下面读到进度页之后装（读库+解码全在后台，账本记里程碑「笔迹到位」）
        trace.phase("图层", detail: "\(session.inkLayers.count)层") { loadInkLayers(documentId: id) }   // 恢复该文档的图层注册表（含自愈补建）
        session.noteTypes = workspace.noteTypes()  // 工作区笔记类型（通用内置兜底，不在列）
        session.noteTypeFilter = .all              // 筛选仅内存，开文档复位
        // 各段 detail 记条数：账本上「注解 154ms」这种数字没有条数就分不清是量大还是单价贵。
        trace.phase("注解", detail: "\(session.textNotes.count)条") { AnnotationTracks.textNotes.load(session, from: workspace, documentId: id) }    // 恢复该文档已落库的文字注解
        trace.phase("高亮", detail: "\(session.highlights.count)条") { AnnotationTracks.highlights.load(session, from: workspace, documentId: id) }   // 恢复该文档已落库的高亮
        trace.phase("图片", detail: "\(session.imageNotes.count)条") { AnnotationTracks.imageNotes.load(session, from: workspace, documentId: id) }  // 恢复该文档已落库的图片笔记
        trace.phase("书签", detail: "\(session.bookmarks.count)条") { loadBookmarks(documentId: id) }    // 恢复该文档已落库的书签（与目录合并显示）
        trace.phase("草稿纸", detail: "\(session.scratchPads.count)张") { loadScratch(documentId: id) }  // 恢复该文档的草稿纸（纸上笔迹后台读，默认不打开任何一张）
    }

    /// 恢复阅读进度：缩放倍率 + 定页 + 精确滚到页内比例（restore 锚点，阅读区会跟随）。返回摆到的页。
    private func restoreProgress(documentId id: String, title: String, pageCount: Int, trace: OpenTrace?) -> Int {
        let p = trace.phase("进度") { workspace.progress(documentId: id) }
        session.restoreZoom = CGFloat(p.zoom)      // 首帧定基准后由 `ReaderView` 套用
        session.readZoom = CGFloat(p.zoom)
        session.restoreHFrac = CGFloat(p.hfrac)    // 横向滚动比例（缩放态/画板模式才非 0）
        session.readHFrac = p.hfrac
        session.canvasMode = p.canvas              // 画板模式（v12）
        let page = min(max(0, p.page), max(0, pageCount - 1))
        session.currentPageIndex = page
        ensureInkWindow(realized: page...page)     // 首窗：进度页 ± pad（阅读区首次 settle 再按真实实化范围补齐）
        lastProgressSave = .now                    // 避免恢复动作立刻又写一遍
        DiagLog.progress("恢复 库里=\(DiagLog.pos(p.page, p.frac)) → 摆到=\(DiagLog.pos(page, p.frac)) "
            + String(format: "zoom=%.3f hfrac=%.3f ", p.zoom, p.hfrac)
            + "共\(pageCount)页 "
            + "留着的旧锚点=\(session.scrollAnchor.map { "\($0.origin)#\($0.seq) \(DiagLog.pos($0.page, $0.frac))" } ?? "无") "
            + DiagLog.doc(id, title))
        // 进度排查基线：**先取**上一篇留下的那条锚点的序号，此后发出来的（含下面这条 restore）
        // 才算「本篇的」；存进度时拿到的锚点序号 ≤ 它，就是上一篇的残留（见 `anchorSeqAtLoad`）。
        anchorSeqAtLoad = session.scrollAnchor?.seq ?? 0
        if page > 0 || p.frac > 0 {
            session.emitAnchor(page: page, frac: p.frac, origin: "restore")
        }
        return page
    }

    /// 这个标签不再显示哪一篇 PDF（换成空标签 / 改开笔记等 / 文件找不到）：上一篇的内容全部清掉。`load` 的两条失败分支共用。
    /// 🔴 **先清内容哈希再重置 OCR**：`reloadOCRState` 见哈希非空就按它把 OCR 重新开起来（原来两条分支都不清哈希：改开笔记后按上一篇
    /// 重开 OCR、重建水印指纹；文件找不到那条连 OCR 都不重置，上一篇的识别文字留在内存里，清理方案 P0-14，自测 `leaveContent`）。
    private func resetContent() {
        session.pdf = nil
        session.title = ""
        session.contentHash = ""
        session.pdfTOC = []; session.customTOC = []; session.tocShowsPDF = false; session.reviewMarks = []; session.toc = []
        clearInk(); clearInkLayers(); session.clearScratch()
        AnnotationTracks.textNotes.clear(session)
        AnnotationTracks.highlights.clear(session)
        AnnotationTracks.imageNotes.clear(session)
        AnnotationTracks.bookmarks.clear(session)
        session.bookmarkDraft = nil
        session.reloadOCRState()
        openedFile = nil            // 回前台时别再拿上一篇的文件去核对「开着的时候被改过没有」
        changedWhileOpen = false
    }

    // MARK: 开着的时候文件被换了内容（`SERVER-MODE-PLAN.md §13.13`）


    private static func modificationDate(_ path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    /// App 回到前台时调：这份 PDF 在别的程序里被改过没有（比如加了目录）。修改时间变了才去算哈希；
    /// 内容真变了就走和打开时同一张「文件已变化」的弹窗——关联为新版本后重新装载，服务器工作区随后把新版本传上去。
    func recheckFileOnActivate() {
        guard !closed, !staged, noteRef == nil, hashMismatch == nil, let id = docID, session.documentId == id,
              let f = openedFile else { return }
        let now = Self.modificationDate(f.path)
        guard now != nil, now != f.mtime else { return }
        openedFile = (f.path, now)
        changedWhileOpen = true
        verifyContentHash(documentId: id, openedPath: f.path, storedHash: session.contentHash)
    }

    /// 目录在**后台**建（2026-09-10 账本：`目录 128~143ms`，是装载段里最大的项之一，全在遍历 PDF 大纲——
    /// 每个条目解 destination、取页对象）。另开一份 `PDFDocument` 专供遍历：主线程那份不能被并发碰
    /// （`PageRenderEngine` 的规矩），开一份只要几毫秒，建完即弃。回主线程按 documentId + contentHash 核对，
    /// 换了文档就丢弃；到位后补一次平板广播（`load()` 里那次广播出去的是空目录）。
    private func buildTOC(documentId id: String, path: String) {
        let hash = session.contentHash
        let align = session.scanAlign
        let t0 = CFAbsoluteTimeGetCurrent()
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let doc = PDFDocument(url: URL(fileURLWithPath: path)) else { return }
            let toc = TOCEntry.build(from: doc, align: align)
            let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
            await MainActor.run { [weak self] in
                guard let self, !self.closed, self.session.documentId == id, self.session.contentHash == hash else { return }
                self.session.pdfTOC = toc
                self.session.applyTOC()
                self.app.broadcastTOC()
                var n = 0
                func count(_ es: [TOCEntry]) { for e in es { n += 1; count(e.children) } }
                count(toc)
                self.session.openTrace?.mark("目录到位", "\(n)项 后台 \(Int(ms.rounded()))ms")
            }
        }
    }

    /// 同路径内容校验：文件仍在但可能已被原地替换。后台重算 hash（`FileHashCache` 的键含大小、inode、带小数的修改时间，
    /// 内容变必重算），与入库版本不符 → 弹窗请用户选「关联为新版本 / 仍打开」。
    private func verifyContentHash(documentId: String, openedPath: String, storedHash: String) {
        guard !storedHash.isEmpty else { return }
        Task.detached(priority: .utility) { [weak self] in
            guard let actual = try? FileHashCache.shared.sha256(of: URL(fileURLWithPath: openedPath)),
                  !actual.isEmpty, actual != storedHash else { return }
            // 内层再捕一次 weak self：直接沿用外层那个 `weak var self` 会跨并发边界引用一个 var
            // （Swift 6 语言模式下是错误）。
            await MainActor.run { [weak self] in
                guard let self else { return }
                // 用户可能已切走文档：仍停留在该文档才提示
                guard self.docID == documentId else { return }
                self.hashMismatch = HashMismatch(docId: documentId, path: openedPath, newHash: actual)
            }
        }
    }

    /// 「文件已变化」→ 关联为新版本（改库，OCR 缓存键跟实际内容走）。
    /// 🔴 第一件事先清 `hashMismatch`：窗格每次同步都看它决定弹不弹（`ReaderPaneController.syncAlerts`），
    /// 不清就会反复弹；而且必须赶在下面改 `session` 之前——那些改动会触发同步，届时它还在就又弹一次。
    func linkAsNewVersion(_ m: HashMismatch) {
        hashMismatch = nil
        if changedWhileOpen {
            // 开着的时候被换的：屏幕上还是旧内容，页数也可能变了——按磁盘上的新文件入库，再整篇重新装载
            changedWhileOpen = false
            let fallback = session.pdf?.pageCount ?? 0
            Task {
                // 新文件的页数在后台数（要解析整份 PDF，P0-30）
                let pages = await Task.detached(priority: .userInitiated) {
                    PDFDocument(url: URL(fileURLWithPath: m.path))?.pageCount
                }.value ?? fallback
                guard docID == m.docId else { return }   // 数页数期间用户切走了：不再动这个标签
                workspace.rekeyLocation(documentId: m.docId, absolutePath: m.path, newHash: m.newHash, pageCount: pages)
                reload()
            }
            return
        }
        workspace.rekeyLocation(documentId: m.docId, absolutePath: m.path,
                                newHash: m.newHash, pageCount: session.pdf?.pageCount ?? 0)
        session.contentHash = m.newHash
        refreshScanAlignForCurrentContent()
        session.reloadOCRState()
    }

    /// 「文件已变化」→ 仍打开（不改库：本次按实际内容打开，下次打开仍会提示）。
    func openAnyway(_ m: HashMismatch) {
        hashMismatch = nil   // 同上，先清
        // 开着的时候被换的：眼前这份是旧内容，什么都不改（库里的哈希、OCR、对齐都还对得上它）；下次打开会再问
        if changedWhileOpen { changedWhileOpen = false; return }
        session.contentHash = m.newHash
        refreshScanAlignForCurrentContent()
        session.reloadOCRState()
    }

    /// 内容哈希原地换了（文件被替换）→ 对齐参数按新内容重取。页面长相变了的话，布局缓存与屏幕快照一并作废
    /// （阅读区挂在 `.id(displayKey)` 上，键一变自己会重建，重建时不能再拿旧布局）。
    private func refreshScanAlignForCurrentContent() {
        let before = session.displayKey
        session.scanAlign = workspace.scanAlign(contentHash: session.contentHash, pageCount: session.pdf?.pageCount ?? 0)
        guard session.displayKey != before else { return }
        session.cachedLayout = nil
    }
}
