import Combine
import CoreGraphics
import Foundation
import PDFKit
import UniCore
import UniStore

/// OCR 文本层：按需识别、缓存、水印块过滤、进度（`OCRBackend`；清理方案 T18 从 DocSession 拆出；状态属性留在主类）。
extension DocSession {
    /// 某页 OCR 行的列/块分组（`OCRFlow.columnGroups`），带缓存——拖选/渲染多次访问不重复跑并查集。
    /// ⚠️ 基于**可见行**（已滤水印）算，下标与 `ocrVisibleRuns(page:)` 一一对应。
    func ocrGroups(page: Int) -> [Int] {
        if let c = ocrGroupCache[page] { return c }
        guard let runs = ocrVisibleRuns(page: page) else { return [] }
        let g = OCRFlow.columnGroups(runs)
        ocrGroupCache[page] = g
        return g
    }


    /// 该页**可见**的 OCR 行：滤掉被判为水印的块。选择/复制/分组/调试上色都用它。
    /// 返回 nil = 该页没有可用文本层（与老的 `ocrRuns[page]` 空判语义一致）。
    func ocrVisibleRuns(page: Int) -> [TextRun]? {
        guard let runs = ocrRuns[page], !runs.isEmpty else { return nil }
        guard ocrIgnoreWatermark else { return runs }
        if let c = ocrVisibleCache[page] { return c.isEmpty ? nil : c }
        let m = ocrMask(page: page, runs: runs)
        let kept = zip(runs, m).compactMap { $1 ? nil : $0 }
        ocrVisibleCache[page] = kept
        return kept.isEmpty ? nil : kept
    }

    /// 清掉一切由 `ocrRuns` + 指纹派生的缓存（可见行 / 掩码 / 分组）。三者必须一起清——
    /// 分组下标是按可见行算的，只清一半就会出现「分组指到别的行」。
    func invalidateOCRDerived() {
        ocrVisibleCache = [:]; ocrMaskCache = [:]; ocrGroupCache = [:]
    }

    /// 该页被判为水印的行（只给调试上色看；正常路径不消费）。
    func ocrWatermarkRuns(page: Int) -> [TextRun] {
        guard ocrIgnoreWatermark, let runs = ocrRuns[page], !runs.isEmpty else { return [] }
        let m = ocrMask(page: page, runs: runs)
        return zip(runs, m).compactMap { $1 ? $0 : nil }
    }

    private func ocrMask(page: Int, runs: [TextRun]) -> [Bool] {
        if let c = ocrMaskCache[page] { return c }
        let m = OCRWatermark.mask(runs: runs, profile: wmProfile)
        ocrMaskCache[page] = m
        return m
    }

    /// 重建水印指纹：**一次性把库里这本书已缓存的全部 OCR 页读出来**做跨页统计。
    /// 为什么不用 `ocrRuns`：阅读区是逐页懒加载的，翻开第一页时手上只有 1 页，跨页重复根本无从谈起；
    /// 而库里往往整本都已经跑完（本文档打开时自动启用 OCR 就是凭这个）。
    /// 读库 + 解码 JSON 都放后台（一本 340 页的书约 3MB；2026-09-10 账本 `OCR 28ms` 全是主线程读这几 MB blob），
    /// 回主线程才落 `wmProfile`。`SQLiteDB` 一条语句一把锁，后台用主线程那条连接是既有做法。
    private func rebuildWatermarkProfile() {
        guard let store, !contentHash.isEmpty else { return }
        let hash = contentHash
        Task.detached(priority: .utility) { [weak self] in
            let pages = OCRPagePayload.decodeAll(store: store, contentHash: hash, provider: OCRBackend.current.providerID)
            guard !pages.isEmpty else { return }
            let profile = OCRWatermark.buildProfile(pages)
            let sampled = pages.count
            await MainActor.run {
                // 换文档后旧任务回来：内容 hash 变了就整个丢弃（同 startNetworkOCR 的守卫）。
                guard let self, self.contentHash == hash else { return }
                self.wmProfilePages = sampled
                self.wmProfile = profile
                self.invalidateOCRDerived()
                self.objectWillChange.send()   // 掩码变了 → 选择/上色要按新的可见行重画
            }
        }
    }

    var ocrDoneCount: Int { max(ocrRuns.count, ocrStoredCount) }
    var ocrTotalPages: Int { pdf?.pageCount ?? 0 }
    /// 这本书在后台还没跑完的页（排队 + 在跑，`OCRJobs`）。
    var ocrPendingCount: Int { contentHash.isEmpty ? 0 : ocrJobs?.progress(contentHash: contentHash)?.pending ?? 0 }
    var ocrRunning: Bool { ocrPendingCount > 0 }
    /// 这本书最近一次识别出错的原因（`OCRJobs` 记着，下次入队清掉）。
    var ocrLastError: String? { contentHash.isEmpty ? nil : ocrJobs?.lastError(contentHash: contentHash) }

    /// 接上工作区的后台 OCR（`DocTabModel` 换文档时调；同一个就不重订）：识别完的页是这本书的就当场显示。
    func attachOCRJobs(_ jobs: OCRJobs) {
        guard ocrJobs !== jobs || ocrJobsSub == nil else { return }
        ocrJobs = jobs
        ocrJobsSub = jobs.pageDone.sink { [weak self] r in self?.ocrPageArrived(r) }
    }

    /// 后台识别完一页（库已经写好了）。不管是这个标签要的、右键「OCR 全部页」的、还是 Agent 要的，是这本书就显示。
    private func ocrPageArrived(_ r: OCRJobs.PageResult) {
        guard !contentHash.isEmpty, r.contentHash == contentHash else { return }
        ocrEnabled = true
        if ocrRuns[r.page] == nil { ocrRuns[r.page] = r.runs }
        if let store, let c = try? store.ocrPageCount(contentHash: contentHash, provider: OCRBackend.current.providerID) {
            ocrStoredCount = c
        }
        // 边跑边识别的新书：每多攒够一批页就重建一次水印指纹（样本越多越准；
        // 样本不足时 `OCRWatermark.mask` 只靠同页伙伴那条判据兜着）。
        if ocrRuns.count >= wmProfilePages + OCRWatermark.minRepeatPages { rebuildWatermarkProfile() }
    }

    /// 换文档时重置 OCR 状态；若该内容已有缓存则自动启用（缓存直接复用，无需重跑）。
    /// 上一本还在后台识别的不停（归 `OCRJobs`，结果照样落库）。
    func reloadOCRState() {
        ocrRuns = [:]
        ocrCacheLoading = []   // 在途的后台缓存读回来按 contentHash 核对，对不上就丢
        ocrEnabled = false
        searchCorpus = nil   // 搜索语料里存着上一份 / 上一个引擎的全书 OCR 文字，下次搜索重读
        invalidateOCRDerived(); wmProfile = OCRWatermark.Profile(); wmProfilePages = 0
        ocrStoredCount = 0
        guard let store, !contentHash.isEmpty else { return }
        if let c = try? store.ocrPageCount(contentHash: contentHash, provider: OCRBackend.current.providerID), c > 0 {
            ocrStoredCount = c
            ocrEnabled = true
            rebuildWatermarkProfile()   // 库里已有整本的识别结果 → 第一页就能按跨页统计滤水印
        }
    }

    /// 用户在 OCR 面板里开关。开 → 立刻处理当前页（reader 的可见窗口会补齐其余）。
    func setOCREnabled(_ on: Bool) {
        ocrEnabled = on
        if on { enqueueOCR([currentPageIndex]) }
    }

    /// 手动「识别全部页」（OCR 面板、右键菜单）：交给后台，排在队尾；库里已有的页跳过。标签关了照跑。
    func ocrAllPages() {
        guard let documentId else { return }
        ocrEnabled = true
        ocrJobs?.enqueue(documentId: documentId, pages: nil, front: false)
    }

    /// 入队若干页（阅读区看到的页）：已识别 / 在跑 / 在读缓存的跳过；缓存命中直接显示；缺的交给后台插队先跑。
    ///
    /// 🔴 **缓存读在后台，一批一次写 `ocrRuns`**（2026-09-10 第三批账本：有 OCR 缓存的那本冷开后首帧
    /// 到 `下一拍` 之间主线程连着忙 350ms、阅读区 body 跑了 7 次，没缓存的那本只要 50ms——这条原来在
    /// `updateRealized` 里**同步**读每页几十 KB 的 blob（外置盘、冷缓存）再逐页写 @Published，
    /// 一页一次整窗重算）。读完回主线程按 contentHash 核对，一次合并写入。
    func enqueueOCR(_ pages: [Int]) {
        guard ocrEnabled else { return }
        let hash = contentHash
        let want = pages.filter { p in
            p >= 0 && p < ocrTotalPages && ocrRuns[p] == nil && !ocrCacheLoading.contains(p)
                && ocrJobs?.isPending(contentHash: hash, page: p) != true
        }
        guard !want.isEmpty, let store else { return }
        ocrCacheLoading.formUnion(want)
        let provider = OCRBackend.current.providerID   // 一次入队问一次引擎，别每页各读各的
        Task.detached(priority: .userInitiated) { [weak self] in
            var found: [Int: [TextRun]] = [:]
            let dec = JSONDecoder()
            for p in want {
                if let row = try? store.ocrPage(contentHash: hash, page: p, provider: provider),
                   let payload = try? dec.decode(OCRPagePayload.self, from: row.payload) {
                    found[p] = payload.runs
                }
            }
            await MainActor.run { [weak self] in
                guard let self, self.contentHash == hash else { return }
                self.ocrCacheLoading.subtract(want)
                guard self.ocrEnabled else { return }
                if !found.isEmpty {
                    var runs = self.ocrRuns
                    for (p, r) in found where runs[p] == nil { runs[p] = r }
                    self.ocrRuns = runs      // 一次写 = 一次整窗重算，而不是一页一次
                    self.openTrace?.mark("OCR缓存到位", "\(found.count)页 后台")
                }
                let missing = want.filter { found[$0] == nil && self.ocrRuns[$0] == nil }
                if !missing.isEmpty, OCRBackend.current.isReady, let id = self.documentId {
                    self.ocrJobs?.enqueue(documentId: id, pages: missing, front: true)
                }
            }
        }
    }
}
