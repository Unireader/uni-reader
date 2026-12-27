import Combine
import CoreGraphics
import Foundation
import PDFKit
import UniCore
import UniStore

/// 全文搜索（T2）：整本书的 OCR 文字 + PDF 自带文字一起搜（`TextSearch`），防抖后台跑（清理方案 T18 从 DocSession 拆出；状态属性留在主类）。
extension DocSession {
    /// 输入防抖（250ms）触发搜索；由 UI 层在 `searchQuery` 变化时调用。
    func scheduleSearch() {
        let q = searchQuery
        searchTask?.cancel()
        searchToken?.cancel()   // 上一轮的结果反正要作废，排在队列里的别再跑
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            await self?.performSearch(q)
        }
    }

    /// 从全工作区搜索的正文命中来：在书里找 `term`，停在 `page` 上的第一处。
    /// 光跳到那一页再搜不行——「最近的一处」可能是上一页的最后一行（2026-12-27 iOS 自测查出，Mac 也是）。
    func find(_ term: String, startingAt page: Int) {
        guard !term.isEmpty else { return }
        searchStartPage = page
        searchQuery = term
        scheduleSearch()
    }

    private func performSearch(_ query: String) async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        searchToken?.cancel()
        guard let pdf, !q.isEmpty else {
            searchMatches = []; currentMatchIndex = nil; isSearching = false
            searchCorpus = nil
            return
        }
        isSearching = true
        if let c = searchCorpus, c.contentHash == contentHash, c.pdfID == ObjectIdentifier(pdf) {} else {
            searchCorpus = TextSearch.Corpus(pdf: pdf, contentHash: contentHash)
        }
        guard let corpus = searchCorpus else { return }
        let token = TextSearch.Token()
        searchToken = token
        // OCR 开着 → 库里整本书的 OCR 文字也搜（内存里的 `ocrRuns` 只是最近翻过的页，拿它补刚识别完、
        // 语料读库之后才落库的页）；没开就只搜 PDF 自带文字。
        let ocr: TextSearch.OCRInput? = ocrEnabled
            ? TextSearch.OCRInput(store: contentHash.isEmpty ? nil : store, provider: OCRBackend.current.providerID,
                                  loaded: ocrRuns, profile: wmProfile, ignoreWatermark: ocrIgnoreWatermark)
            : nil
        let found = await corpus.search(TextSearch.Request(query: q, align: scanAlign, ocr: ocr), token: token)
        // 过期结果丢弃：搜索期间用户又改了词，只认最新一次。
        guard let matches = found, !token.isCancelled,
              searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == q else { return }
        searchMatches = matches
        isSearching = false
        // 新一轮搜索的首个跳转目标不是文档里排最前的那个，是离当前阅读位置最近的那个
        // （用户 2026-09-17 拍板：正在看第 300 页时搜索，不该先跳回第 1 页）。
        let start = searchStartPage.flatMap { p in matches.firstIndex { $0.page == p } }
        searchStartPage = nil
        if matches.isEmpty { currentMatchIndex = nil } else { jumpToMatch(start ?? nearestMatchIndex(in: matches)) }
    }

    /// `matches` 里离当前阅读位置（`currentMark`）最近的下标，按文档纵向距离（page+frac）算，
    /// 前后不分方向——就是「哪个离我最近」。
    private func nearestMatchIndex(in matches: [TextMatch]) -> Int {
        let cur = Double(currentMark.page) + currentMark.frac
        var best = 0
        var bestDist = Double.greatestFiniteMagnitude
        for (i, m) in matches.enumerated() {
            let dist = abs(Double(m.page) + m.frac - cur)
            if dist < bestDist { bestDist = dist; best = i }
        }
        return best
    }

    func clearSearch() {
        searchTask?.cancel()
        searchToken?.cancel()
        searchCorpus = nil
        searchQuery = ""
        searchMatches = []
        currentMatchIndex = nil
        isSearching = false
    }

    func nextMatch() { advanceMatch(by: 1) }
    func prevMatch() { advanceMatch(by: -1) }
    /// 搜索结果浮窗里点了某一条。
    func selectMatch(_ index: Int) { jumpToMatch(index) }

    private func advanceMatch(by delta: Int) {
        guard !searchMatches.isEmpty else { return }
        let n = searchMatches.count
        let cur = currentMatchIndex ?? -1
        jumpToMatch(((cur + delta) % n + n) % n)
    }

    private func jumpToMatch(_ index: Int) {
        guard searchMatches.indices.contains(index) else { return }
        currentMatchIndex = index
        let m = searchMatches[index]
        // 记历史：同一个搜索词的连续「下一个」会就地更新那一条，不会刷屏（`JumpHistory` 规则 ③）。
        jump(page: m.page, frac: m.frac, kind: .search,
             label: searchQuery.trimmingCharacters(in: .whitespacesAndNewlines), origin: "search")
    }
}
