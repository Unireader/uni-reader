import Foundation
import PDFKit
import UniCore

/// 平板 / 参考窗按需取的图：页图（`/page.png`）、参考文档元信息（`/docmeta`）、画板与笔记上的图（`/image`）、习题原题图（`/exercise.png`）。
///
/// 这些请求在 `LANServer` 的服务队列上处理，所以从 `AppModel`（主线程）拆出来单独成一个对象（清理方案 P0-9，`CLEANUP-PLAN.md` T3 连带）：
/// 主线程只往里**注入**（文档源、参考索引、可取的图），服务队列只**读与渲染**；所有状态由 `lock` 护着。
/// 这样 `AppModel` 可以整体标 `@MainActor`，而服务队列碰不到任何会话或模型。
final class PadRenderService: @unchecked Sendable {   // 可变状态全在 `lock` 里
    private let lock = NSLock()

    // MARK: 平板当前跟随的那篇

    private var padPDF: PDFDocument?
    private var padKey = ""              // = 文档显示身份（`DocSession.displayKey`），作缓存/版本键
    /// 平板页图按对齐后的页面出（`SCAN-ALIGN-PLAN.md §4`）。与 `padKey` 同批换、同一把锁。
    private var padAlign: ScanAlignTable?
    /// 平板页图缓存。**按字节记额度**（`cost` = 编码后的字节数）：档位化之后同一页会有不止一份，
    /// 按条数记的 `countLimit` 拦不住内存。256MB 够装满一整本中等厚度的书的常看那几十页。
    private let pageCache: NSCache<NSString, NSData> = {
        let c = NSCache<NSString, NSData>()
        c.totalCostLimit = 256 * 1024 * 1024
        return c
    }()

    /// 更新按页渲染的文档源。主线程调用（`AppModel.push()` 每次翻页都会调进来）。
    ///
    /// ⚠️ **必须为平板另开一个 `PDFDocument` 实例，严禁共用 `session.pdf`**（2026-07-27 实测定）：
    /// PDFKit 的 `PDFDocument`/`PDFPage` 不是线程安全的，而两条渲染管线跑在不同队列上——
    /// 平板页图在 `LANServer` 的服务 queue（`pageProvider` → `renderPage`），Mac 阅读区在
    /// `PageRenderEngine` 的串行队列。共用同一个文档对象 = 两个后台队列并发操作同一份 PDFKit
    /// 内部状态，实测表现为 **Mac 阅读区整片白屏、须手动翻页才恢复**（旧实现里平板那张图是在
    /// 主线程渲的，撞不上；把它挪下主线程修翻页卡顿后，这条竞争才暴露出来）。
    /// 各开各的实例即彻底解耦：`PDFDocument` 惰性解析，多开一份主要只是 xref 表的内存。
    /// 取不到 URL（极少见）时退回共用——功能优先，这条路径本来就没有并发保证。
    func setPad(pdf: PDFDocument, key: String, align: ScanAlignTable?) {
        lock.lock(); defer { lock.unlock() }
        // 同文档已建好独立实例就不重开
        guard padKey != key || padPDF == nil else { return }
        padAlign = align
        // ⚠️ **换文档不清 `pageCache`**（2026-08-29 修，用户报「平板切标签页每次都要重新加载 PDF 页」）：
        // 缓存键里本来就带 `padKey`（= contentHash），两篇文档的页图不会串；一清，平板切回
        // 上一篇就得让 Mac 把每一页重渲一遍，而这活儿占的是 `LANServer` 那条串行 queue（连笔迹 RT
        // 一起压）。额度是按字节的 NSCache，多留一篇挤不爆；真挤了也只是按 LRU 淘汰。
        padKey = key
        padPDF = pdf.documentURL.flatMap { PDFDocument(url: $0) } ?? pdf
    }

    /// 已经没有任何会话在用这份平板渲染副本了 → **立刻**丢掉它（连参考文档那份一起）。主线程调用。
    /// `inUse`：开着的会话的显示身份——平板那份的身份还在里面就留着。
    ///
    /// ⚠️ 这是个 App 级单例持有的独立 `PDFDocument`（= 一个一直开着的文件）：不显式清的话，
    /// 关掉全部窗口后它仍吊着最后看过的那本书，工作区所在的**可移动硬盘照样弹不出去**
    /// （用户 2026-08-05 报）—— 会话那边清干净了也没用，漏一处就前功尽弃。
    func releaseIfUnused(inUse: Set<String>) {
        releaseRef()
        lock.lock(); defer { lock.unlock() }
        guard padPDF != nil else { return }
        if !padKey.isEmpty, inUse.contains(padKey) { return }
        padPDF = nil
        padKey = ""
        padAlign = nil
        pageCache.removeAllObjects()
    }

    // MARK: 参考窗（`/page.png?d=` 与 `/docmeta?d=`）

    /// 参考文档的渲染实例。**又是独立的一份**，理由与 `padPDF` 完全相同（PDFKit 文档对象
    /// 不能跨队列共用，2026-07-27 阅读区整片白屏那笔账）；这一份只归服务 queue 用。
    /// 只留最近一本——参考窗一次只看一本书，换书即换实例。
    private var refPDF: PDFDocument?
    private var refDocId = ""
    private var refKey = ""      // = 显示身份（内容哈希，开着扫描页对齐时带戳），页图缓存/磁盘缓存的键前缀
    private var refAlign: ScanAlignTable?
    /// 库文档 id → 路径/哈希/标题/进度。主线程注入（`WorkspaceManager` 是 `@MainActor`，服务 queue 够不着它）。
    private var refIndex: [String: RefDocInfo] = [:]

    /// 主线程注入参考索引（书库变了才会真的换一份）。
    func setRefIndex(_ idx: [String: RefDocInfo]) {
        lock.lock()
        if idx.count != refIndex.count || idx != refIndex { refIndex = idx }
        lock.unlock()
    }

    /// 参考文档也要能**当场放掉**：它同样是「一直开着的文件」，漏一处工作区所在的可移动硬盘
    /// 就弹不出去（2026-08-05 那笔账）。主线程调用。
    func releaseRef() {
        lock.lock()
        refPDF = nil
        refDocId = ""
        refKey = ""
        lock.unlock()
    }

    /// 服务 queue 上按 id 取参考文档的渲染实例。**必须在 `lock` 内调用。**
    private func refDocLocked(_ docId: String) -> (PDFDocument?, String, ScanAlignTable?) {
        if docId == refDocId, refPDF != nil { return (refPDF, refKey, refAlign) }
        guard let info = refIndex[docId] else { return (nil, "", nil) }
        let doc = PDFDocument(url: URL(fileURLWithPath: info.path))
        refPDF = doc
        refDocId = doc == nil ? "" : docId
        refKey = doc == nil ? "" : (info.hash.isEmpty ? docId : info.displayKey)
        refAlign = doc == nil ? nil : info.align
        return (refPDF, refKey, refAlign)
    }

    /// 参考窗要的文档元信息：页尺寸表 + 页数 + 进度。**JSON 走 HTTP，刻意不进线格式**——
    /// 加一条带大数组的消息就要三端同步 + 重出字节向量（`PROTOCOL.md` 开头那条），
    /// 而这只是客户端自己按需拉一次的只读数据（同 `/info` 的先例）。服务 queue 上调用。
    func refDocMeta(_ docId: String) -> Data? {
        lock.lock()
        let info = refIndex[docId]
        let (pdf, _, align) = refDocLocked(docId)
        lock.unlock()
        guard let info, let pdf else { return nil }
        var pages: [[Double]] = []
        pages.reserveCapacity(pdf.pageCount)
        for i in 0..<pdf.pageCount {
            guard let p = pdf.page(at: i) else { pages.append([612, 792]); continue }
            // 与页内笔迹/平板 `layout` 同一个口径：CropBox 有效则 CropBox、否则 MediaBox，含 rotation；
            // 开着扫描页对齐就是对齐后的页面尺寸。
            let sz = PageBitmap.displaySize(p, align: align?.page(i))
            pages.append([Double(sz.width), Double(sz.height)])
        }
        let dict: [String: Any] = [
            "title": info.title, "pageCount": pdf.pageCount,
            "readPage": info.readPage, "readFrac": info.readFrac, "pages": pages,
        ]
        return try? JSONSerialization.data(withJSONObject: dict)
    }

    // MARK: 页图

    /// 渲染平板当前会话的第 idx 页（缓存命中直接返回）。服务 queue 上调用。
    /// `req.docId` 非空 = 参考窗在取**别的**文档的页图，走 `refPDF` 那份实例。
    func renderPage(_ req: LANServer.PageImageRequest) -> Data? {
        let t0 = CFAbsoluteTimeGetCurrent()
        let idx = req.index
        lock.lock()
        let pdf: PDFDocument?
        let key: String
        let align: ScanAlignTable?
        if req.docId.isEmpty {
            pdf = padPDF
            key = padKey
            align = padAlign
        } else {
            (pdf, key, align) = refDocLocked(req.docId)
        }
        // 缓存键必须含宽度与格式：平板按视口宽度取图（`?w=`），同一页会有不止一个档位。
        let ck = "\(key)#\(idx)@\(req.width)/\(req.format.name)" as NSString
        if let cached = pageCache.object(forKey: ck) {
            lock.unlock()
            DiagLog.pad("页图 #\(idx)@\(req.width) 缓存命中 \(DiagLog.ms(CFAbsoluteTimeGetCurrent() - t0))，\(cached.length / 1024)KB")
            return cached as Data
        }
        lock.unlock()

        // 内存没有再问磁盘：这张图很可能上次开这本书时就渲过了（跨换文档/关窗/重启都留着，
        // 见 `PageDiskCache`）。读几百 KB 是几毫秒，而重渲是 100~300ms 且压着本条串行 queue。
        if let disk = PageDiskCache.shared.data(for: ck as String), !disk.isEmpty {
            lock.lock(); pageCache.setObject(disk as NSData, forKey: ck, cost: disk.count); lock.unlock()
            DiagLog.pad("页图 #\(idx)@\(req.width) 磁盘命中 \(DiagLog.ms(CFAbsoluteTimeGetCurrent() - t0))，\(disk.count / 1024)KB")
            return disk
        }

        DiagLog.pad("页图 #\(idx)@\(req.width) 未命中，开渲…")
        guard let pdf, idx >= 0, idx < pdf.pageCount, let page = pdf.page(at: idx),
              let data = PageRenderer.image(page: page, pixelWidth: CGFloat(req.width), format: req.format,
                                            align: align?.page(idx)) else {
            DiagLog.pad("页图 #\(idx)@\(req.width) 渲染失败（\(DiagLog.ms(CFAbsoluteTimeGetCurrent() - t0))）")
            return nil
        }
        // cost = 字节数：档位化之后同一页可能有好几份，按条数记的 NSCache 拦不住内存
        lock.lock(); pageCache.setObject(data as NSData, forKey: ck, cost: data.count); lock.unlock()
        PageDiskCache.shared.store(data, for: ck as String)   // 异步落盘，不占本条服务 queue
        DiagLog.pad("页图 #\(idx)@\(req.width) 渲染完成 \(DiagLog.ms(CFAbsoluteTimeGetCurrent() - t0))，\(data.count / 1024)KB")
        return data
    }

    // MARK: 画板 / 笔记上的图（`/image?h=`）与习题原题图（`/exercise.png?id=`）

    /// 平板 `/image?h=` 能取的图：当前跟随的画板上的那几张（sha → 文件）。主线程注入（`AppModel+Board.broadcastBoardImages`）。
    private var boardImageFiles: [String: URL] = [:]
    /// 同一个 `/image?h=` 还能取的：平板正在看的那篇 Markdown 笔记里的图（`PROTOCOL.md §4.10`，
    /// `AppModel+MarkdownPad.broadcastMarkdownNote` 注入）。
    private var noteImageFiles: [String: URL] = [:]
    /// 平板 `/exercise.png?id=` 能取的题：平板开着那组里有出处页的题（id → 渲染要的东西，`AppModel+Exercise.pushExerciseDeck` 注入）。
    private var exerciseImageIndex: [String: ExerciseImageSource] = [:]

    func setBoardImageFiles(_ m: [String: URL]) {
        lock.lock(); boardImageFiles = m; lock.unlock()
    }
    func setNoteImageFiles(_ m: [String: URL]) {
        lock.lock(); noteImageFiles = m; lock.unlock()
    }
    func setExerciseImages(_ m: [String: ExerciseImageSource]) {
        lock.lock(); exerciseImageIndex = m; lock.unlock()
    }

    /// 只认登记过的 sha（不拿请求里的字符串拼路径）。服务 queue 上调用。
    func imageFile(sha: String) -> URL? {
        lock.lock(); defer { lock.unlock() }
        return boardImageFiles[sha] ?? noteImageFiles[sha]
    }

    /// 只认平板开着那组里的题。服务 queue 上调用。
    func exerciseImage(id: String, pixelWidth: Int) -> Data? {
        lock.lock()
        let src = exerciseImageIndex[id]
        lock.unlock()
        guard let src else { return nil }
        return ExerciseOriginal.jpeg(src, pixelWidth: pixelWidth)
    }
}
