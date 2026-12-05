import Foundation
import PDFKit
import UniCore
import UniStore

/// 离主线程读 PDF（方案 §5.1 `MCPDocReader` / §5.3 第 1 条）：
/// 🔴 `session.pdf` 只许主线程碰，所以这里**按路径另开一份 `PDFDocument`**，LRU 缓存 4 份，
/// 全部工作在自己的串行队列 `mcp.doc` 上。它只读文件、不持有会话，文档/工作区关闭时不必同步清。
final class MCPDocReader {
    static let shared = MCPDocReader()

    private let queue = DispatchQueue(label: "tech.xvanturing.unireader.mcp.doc", qos: .userInitiated)

    private struct Entry { let doc: PDFDocument; var lastUsed: CFAbsoluteTime }
    private var docs: [String: Entry] = [:]          // path → 文档（只在 queue 上碰）
    private let maxDocs = 4

    /// OCR 文本层缓存：内容 hash + 引擎 → (各页行, 水印指纹, 读进来时库里的版本戳)。读一本书的全部 OCR 页要几 MB，别每次调用都读。
    ///
    /// 🔴 **每次用之前先核对版本戳**（`LibraryStore.ocrStamp`，一条 COUNT + MAX 的查询）：原先读进来就一直用，
    /// Agent 先读了还没识别的页、再 `run_ocr`、再读，拿到的永远是识别之前那份——库里明明有字，`read_pages` 一直回
    /// 「还没有 OCR 文字」，Agent 绕着 run_ocr / read_pages 转了几分钟（2026-10-11 Kimi 会话日志，用户 2026-10-27 报）。
    /// 键里带上引擎：换了 OCR 引擎读的是另一份缓存。
    private struct OCRBook {
        let pages: [Int: [TextRun]]
        let profile: OCRWatermark.Profile
        let stamp: String
        var lastUsed: CFAbsoluteTime
    }
    private var ocrBooks: [String: OCRBook] = [:]
    private let maxOCRBooks = 2

    /// 判「这一页有没有原生文本」的门槛（与 `NativePDFTextProvider.isLikelyScanned` 同一条）。
    static let nativeMinChars = 8

    // MARK: - 队列

    /// 在 `mcp.doc` 队列上拿到（或打开）文档再干活。文件打不开抛 `MCPToolError`。
    func withDocument<T>(path: String, _ body: @escaping (PDFDocument) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                do {
                    let doc = try self.open(path)
                    cont.resume(returning: try body(doc))
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    private func open(_ path: String) throws -> PDFDocument {
        let now = CFAbsoluteTimeGetCurrent()
        if var e = docs[path] {
            e.lastUsed = now; docs[path] = e
            return e.doc
        }
        guard FileManager.default.fileExists(atPath: path) else {
            throw MCPToolError("file not found: \(path)")
        }
        guard let doc = PDFDocument(url: URL(fileURLWithPath: path)) else {
            throw MCPToolError("cannot open PDF: \(path)")
        }
        if docs.count >= maxDocs, let victim = docs.min(by: { $0.value.lastUsed < $1.value.lastUsed })?.key {
            docs.removeValue(forKey: victim)
        }
        docs[path] = Entry(doc: doc, lastUsed: now)
        return doc
    }

    // MARK: - 文本

    struct PageText {
        let index: Int          // 内部 0 起
        let label: String?      // 书自己印的页码（与序号不同才给）
        let native: String      // 原生文本（可能为空）
    }

    /// 若干页的原生文本（`PDFPage.string`）。
    func nativeTexts(path: String, pages: [Int]) async throws -> [PageText] {
        try await withDocument(path: path) { doc in
            pages.map { i in
                let page = doc.page(at: i)
                let text = page?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return PageText(index: i, label: Self.label(of: page, index: i), native: text)
            }
        }
    }

    /// 抽样：前 `count` 页里有几页有原生文本（`get_document.text`，让 Agent 知道这本能不能直接读字）。
    func nativeSample(path: String, count: Int) async throws -> (sampled: Int, withText: Int) {
        try await withDocument(path: path) { doc in
            let n = min(count, doc.pageCount)
            var withText = 0
            for i in 0..<n where (doc.page(at: i)?.string?.trimmingCharacters(in: .whitespacesAndNewlines).count ?? 0) >= Self.nativeMinChars {
                withText += 1
            }
            return (n, withText)
        }
    }

    struct Summary {
        let pageCount: Int
        let firstPageSize: CGSize
        let toc: [TOCEntry]
    }

    /// 页数、首页尺寸、目录树（`TOCEntry.build` 与阅读区同一份实现）。
    /// `align` = 扫描页对齐参数表（没开传 nil），下同：页尺寸 / 目录落点 / 命中框 / 页图都按对齐后的页面。
    func summary(path: String, includeTOC: Bool, align: ScanAlignTable?) async throws -> Summary {
        try await withDocument(path: path) { doc in
            let size = doc.page(at: 0).map { PageBitmap.displaySize($0, align: align?.page(0)) } ?? .zero
            return Summary(pageCount: doc.pageCount, firstPageSize: size,
                           toc: includeTOC ? TOCEntry.build(from: doc, align: align) : [])
        }
    }

    // MARK: - 搜索（批 2）

    struct Hit {
        let index: Int              // 内部 0 起
        let snippet: String
        let rects: [CGRect]         // 归一化行框（页局部）
        let source: String          // native / ocr
    }

    /// 原生文本搜索：`PDFDocument.findString`（与 ⌘F 同一条路），命中前后各扩 `context` 个字符做摘要。
    /// `pages` = nil 不限页。结果按页、页内位置排序；最多 `maxHits` 条。
    func searchNative(path: String, query: String, pages: Set<Int>?, context: Int, maxHits: Int,
                      align: ScanAlignTable?) async throws -> [Hit] {
        try await withDocument(path: path) { doc in
            let sels = doc.findString(query, withOptions: [.caseInsensitive, .diacriticInsensitive])
            var out: [Hit] = []
            for sel in sels {
                guard let page = sel.pages.first else { continue }
                let idx = doc.index(for: page)
                guard idx >= 0, idx < doc.pageCount else { continue }
                if let pages, !pages.contains(idx) { continue }
                let rects = PageGeometry.normalizedLineRects(of: sel, in: doc, align: { align?.page($0) })[idx] ?? []
                // 摘要：复制一份选区往两头扩，取字符串再把换行压平
                let wide = sel.copy() as! PDFSelection
                wide.extend(atStart: context)
                wide.extend(atEnd: context)
                let snippet = Self.flatten(wide.string ?? sel.string ?? "")
                out.append(Hit(index: idx, snippet: snippet, rects: rects, source: "native"))
                if out.count >= maxHits { break }
            }
            return out.sorted { a, b in
                a.index != b.index ? a.index < b.index : (a.rects.first?.minY ?? 0) < (b.rects.first?.minY ?? 0)
            }
        }
    }

    /// OCR 缓存里搜：逐行不区分大小写的包含匹配（与 `DocSession.searchOCR` 同法），摘要 = 命中那一行。
    func searchOCR(store: LibraryStore, contentHash: String, query: String, pages: Set<Int>?, maxHits: Int) async -> [Hit] {
        guard !contentHash.isEmpty else { return [] }
        return await withCheckedContinuation { cont in
            queue.async {
                let book = self.ocrBook(store: store, contentHash: contentHash)
                var out: [Hit] = []
                for idx in book.pages.keys.sorted() {
                    if let pages, !pages.contains(idx) { continue }
                    guard let runs = book.pages[idx] else { continue }
                    let mask = OCRWatermark.mask(runs: runs, profile: book.profile)
                    for (r, isWM) in zip(runs, mask) where !isWM {
                        guard r.text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil else { continue }
                        // 框按命中的字符裁（同 add_highlight 的口径），裁不出来才给整行
                        let rects = MCPQuoteLocator.locate(quote: query, in: [r]) ?? [r.rect]
                        out.append(Hit(index: idx, snippet: Self.flatten(r.text), rects: rects, source: "ocr"))
                        if out.count >= maxHits { cont.resume(returning: out); return }
                    }
                }
                cont.resume(returning: out)
            }
        }
    }

    /// 在某一页上找一段原文（批 3 `add_note` / `add_highlight` 的锚点）：**先在 OCR 缓存的行里找**，
    /// 没有再原生 `findString`。返回归一化行框；找不到 → nil，**不猜**。
    ///
    /// 🔴 OCR 优先（2026-10-03 用户拍板「Agent 优先用 App 的 OCR，而不是 PDF 的文字层」）：阅读区有 OCR 缓存就自动开 OCR，
    /// 手动划字走的是 OCR 行框；扫描书自带的隐形文字层字框普遍偏大（实测单行上下多出 5~10px、行尾超出版心），
    /// 原来原生优先时 Agent 建的高亮比手动的高一截，多行时压到相邻行。
    func locate(path: String, store: LibraryStore?, contentHash: String, index: Int, quote: String,
                align: ScanAlignTable?) async throws -> [CGRect]? {
        if let store, !contentHash.isEmpty {
            let ocr: [CGRect]? = await withCheckedContinuation { cont in
                queue.async {
                    let book = self.ocrBook(store: store, contentHash: contentHash)
                    guard let runs = book.pages[index] else { cont.resume(returning: nil); return }
                    let mask = OCRWatermark.mask(runs: runs, profile: book.profile)
                    let visible = zip(runs, mask).compactMap { $1 ? nil : $0 }
                    // 🔴 按字符裁剪，不给整行（整行的末端是行末，图钉会跑到最右边；见 `MCPQuoteLocator`）
                    cont.resume(returning: MCPQuoteLocator.locate(quote: quote, in: visible))
                }
            }
            if let ocr { return ocr }
        }
        return try await withDocument(path: path) { doc in
            for sel in doc.findString(quote, withOptions: [.caseInsensitive, .diacriticInsensitive]) {
                guard let page = sel.pages.first, doc.index(for: page) == index else { continue }
                let rects = PageGeometry.normalizedLineRects(of: sel, in: doc, align: { align?.page($0) })[index] ?? []
                if !rects.isEmpty { return rects }
            }
            return nil
        }
    }

    /// 摘要用：换行/连续空白压成一个空格。
    static func flatten(_ s: String) -> String {
        s.split(whereSeparator: { $0.isNewline || $0 == " " || $0 == "\t" }).joined(separator: " ")
    }

    // MARK: - 页图（批 2）

    struct Rendered {
        let data: Data
        let width: Int
        let height: Int
        let mime: String
    }

    /// 渲一页（与平板 `/page.png` 同一条原语：`PageBitmap.render` + `PageRenderer.encode`）。
    /// `marks` 非空 = 把用户的笔迹与高亮叠画上去（`render_page` 的 `include_marks`）。
    /// `region`（页内归一化 `[x, y, w, h]`，左上原点）= 只要这一块：整页按「这一块 ≈ `pixelWidth` 宽」放大来渲
    /// （整页最宽 `regionMaxPagePixels`），叠完笔迹再裁——笔迹与页面同一套坐标，裁前叠才对得上。
    func render(path: String, index: Int, pixelWidth: Int, format: PageRenderer.Format,
                align: ScanAlignTable?, marks: MCPPageMarks? = nil, region: CGRect? = nil) async throws -> Rendered {
        try await withDocument(path: path) { doc in
            guard let page = doc.page(at: index) else { throw MCPToolError("page \(index + 1) not found") }
            let pa = align?.page(index)
            let disp = PageBitmap.displaySize(page, align: pa)
            guard disp.width > 0, disp.height > 0 else { throw MCPToolError("page \(index + 1) has no size") }
            let clip = region.map { $0.intersection(CGRect(x: 0, y: 0, width: 1, height: 1)) }
            if let clip, clip.isNull || clip.width < 0.01 || clip.height < 0.01 {
                throw MCPInvalidParams("region must lie inside the page and be at least 1% wide and high")
            }
            let want = CGFloat(pixelWidth) / (clip?.width ?? 1)
            let px = Int(min(want, disp.width * 4, clip == nil ? .greatestFiniteMagnitude : Self.regionMaxPagePixels).rounded())
            guard px > 0, let base = PageBitmap.render(page: page, pixelWidth: px, align: pa) else {
                throw MCPToolError("cannot render page \(index + 1)")
            }
            var cg = (marks.flatMap { $0.isEmpty ? nil : $0.draw(over: base) }) ?? base
            if let clip {
                let W = CGFloat(cg.width), H = CGFloat(cg.height)
                let r = CGRect(x: clip.minX * W, y: clip.minY * H, width: clip.width * W, height: clip.height * H).integral
                guard let cut = cg.cropping(to: r) else { throw MCPToolError("cannot crop page \(index + 1)") }
                cg = cut
            }
            guard let data = PageRenderer.encode(cg, format: format) else {
                throw MCPToolError("cannot render page \(index + 1)")
            }
            return Rendered(data: data, width: cg.width, height: cg.height, mime: format.contentType)
        }
    }

    /// 裁一块时整页最多渲多宽（像素）：一块很小时别为了放大把整页渲成几亿像素。
    static let regionMaxPagePixels: CGFloat = 4800

    private static func label(of page: PDFPage?, index: Int) -> String? {
        guard let l = page?.label?.trimmingCharacters(in: .whitespaces), !l.isEmpty, l != String(index + 1) else { return nil }
        return l
    }

    // MARK: - OCR 缓存

    /// 某几页的 OCR 文本（库里 `ocr_page` 的缓存）：行按版面拼成段落，滤掉平铺水印
    /// （`OCRWatermark`，与阅读区 `ocrVisibleRuns` 同一条判据）。没缓存的页不在返回里。
    ///
    /// `LibraryStore` 一条语句一把锁，后台用主线程那条连接是既有做法（`DocSession.rebuildWatermarkProfile` 同款）。
    func ocrTexts(store: LibraryStore, contentHash: String, pages: [Int]) async -> [Int: String] {
        guard !contentHash.isEmpty else { return [:] }
        return await withCheckedContinuation { cont in
            queue.async {
                let book = self.ocrBook(store: store, contentHash: contentHash)
                var out: [Int: String] = [:]
                for i in pages {
                    guard let runs = book.pages[i], !runs.isEmpty else { continue }
                    let mask = OCRWatermark.mask(runs: runs, profile: book.profile)
                    let kept = zip(runs, mask).compactMap { $1 ? nil : $0 }
                    let text = Self.joinRuns(kept)
                    if !text.isEmpty { out[i] = text }
                }
                cont.resume(returning: out)
            }
        }
    }

    /// 库里这本书有几页 OCR 缓存（`get_document.text.ocr_cached_pages`）。
    func ocrPageCount(store: LibraryStore, contentHash: String) async -> Int {
        guard !contentHash.isEmpty else { return 0 }
        return await withCheckedContinuation { cont in
            queue.async {
                cont.resume(returning: (try? store.ocrPageCount(contentHash: contentHash, provider: OCRBackend.current.providerID)) ?? 0)
            }
        }
    }

    private func ocrBook(store: LibraryStore, contentHash: String) -> OCRBook {
        let now = CFAbsoluteTimeGetCurrent()
        let provider = OCRBackend.current.providerID
        let key = contentHash + "\u{1}" + provider
        let stamp = (try? store.ocrStamp(contentHash: contentHash, provider: provider)) ?? ""
        if var b = ocrBooks[key], b.stamp == stamp {
            b.lastUsed = now; ocrBooks[key] = b
            return b
        }
        ocrBooks.removeValue(forKey: key)   // 库里变了：整本重读（水印指纹也跟着重算）
        var pages: [Int: [TextRun]] = [:]
        if let raw = try? store.allOCRPayloads(contentHash: contentHash, provider: provider) {
            let dec = JSONDecoder()
            for (page, data) in raw {
                if let payload = try? dec.decode(OCRPagePayload.self, from: data) { pages[page] = payload.runs }
            }
        }
        let book = OCRBook(pages: pages, profile: OCRWatermark.buildProfile(pages), stamp: stamp, lastUsed: now)
        if ocrBooks.count >= maxOCRBooks, let victim = ocrBooks.min(by: { $0.value.lastUsed < $1.value.lastUsed })?.key {
            ocrBooks.removeValue(forKey: victim)
        }
        ocrBooks[key] = book
        return book
    }

    /// 把 OCR 行拼成可读文本：按 y 分行（垂直中心落在上一行高度的一半以内算同一行），行内按 x 排，
    /// 行内相邻块中文直接接、西文补空格（与 `String.flattenedQuote` 同一条判据），行间换行。
    static func joinRuns(_ runs: [TextRun]) -> String {
        let sorted = runs.sorted { $0.y != $1.y ? $0.y < $1.y : $0.x < $1.x }
        var lines: [[TextRun]] = []
        var lineCenter = 0.0, lineH = 0.0
        for r in sorted {
            let c = r.y + r.h / 2
            if let last = lines.last, !last.isEmpty, abs(c - lineCenter) <= max(lineH, r.h) * 0.5 {
                lines[lines.count - 1].append(r)
                lineH = max(lineH, r.h)
            } else {
                lines.append([r])
                lineCenter = c; lineH = r.h
            }
        }
        var out: [String] = []
        for line in lines {
            var s = ""
            for r in line.sorted(by: { $0.x < $1.x }) {
                let t = r.text.trimmingCharacters(in: .whitespaces)
                if t.isEmpty { continue }
                if let a = s.last, let b = t.first, !(a.isCJKLike && b.isCJKLike) { s += " " }
                s += t
            }
            if !s.isEmpty { out.append(s) }
        }
        return out.joined(separator: "\n")
    }
}
