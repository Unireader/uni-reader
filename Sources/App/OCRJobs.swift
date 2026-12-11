import Combine
import CoreGraphics
import Foundation
import PDFKit
import UniCore
import UniStore

/// 工作区级的后台 OCR（2026-12-11 用户要：「支持在后台 OCR，PDF 标签关闭任务还可以继续执行；右键加上 OCR 全部」）。
///
/// 原来识别挂在每个标签的 `DocSession` 上，任务只弱引用会话，标签一关结果就丢了。现在排队、出图、调接口、落库都在这里，
/// 一个工作区一份（`WorkspaceManager.ocrJobs`），标签只订结果（`pageDone`）和进度（`changes`）：
/// - 每本书（按内容哈希）一个任务：自己开一份 `PDFDocument` 只在 `renderQueue` 上出图（PDFKit 不是线程安全的，
///   不和阅读区那份共用，理由同 `PadRenderService.setPad`），带上这份内容的扫描页对齐参数；没有活了就放掉那份文件。
/// - 全工作区最多同时 `maxConcurrent` 页在识别。阅读区看到的页插到队首（`front`），「OCR 全部页」排在队尾。
/// - 每页开跑前先在后台查库里有没有（有就跳过、不出图不调接口）：所以入队可以当场做完，进度也准。
/// - 工作区关掉（最后一扇窗关了、库要关）时 `cancelAll`：没有库就落不了结果。
@MainActor
final class OCRJobs {
    struct Progress: Equatable {
        /// 还没跑完的页（排队 + 在跑）。
        var pending: Int
        /// 库里这本书（这个引擎）已识别的页数。
        var stored: Int
        var total: Int
        var lastError: String?
    }

    struct PageResult {
        let contentHash: String
        let page: Int
        let runs: [TextRun]
    }

    /// 识别一张图（测试换成假的，不连真服务）。
    static var recognizer: (CGImage, PaddleOCR.Config) async throws -> [TextRun] = { img, config in
        try await PaddleOCR.recognize(image: img, config: config)
    }
    /// OCR 出图用的串行队列（各任务的 `PDFDocument` 只在这里用）。
    static let renderQueue = DispatchQueue(label: "tech.xvanturing.unireader.ocr-render", qos: .userInitiated)
    /// 出图宽度（像素）。
    static let renderWidth = 2400

    let maxConcurrent = 3
    /// 一页识别完、已落库：开着同一份内容的标签据此显示文字层。
    let pageDone = PassthroughSubject<PageResult, Never>()
    /// 某本书的进度变了（入队 / 开跑 / 跑完 / 出错 / 停止），带内容哈希。
    let changes = PassthroughSubject<String, Never>()

    private final class Job {
        let hash: String
        let documentId: String
        let path: String
        let pageCount: Int
        let align: ScanAlignTable?
        let config: PaddleOCR.Config
        var queue: [Int] = []
        var queued = Set<Int>()
        var active = Set<Int>()
        var tasks: [Int: Task<Void, Never>] = [:]
        /// 出图那份 `PDFDocument`：主线程建好、只在 `renderQueue` 上用；没有活了就放掉。
        var pdf: PDFDocument?
        var stored = 0

        init(hash: String, documentId: String, path: String, pageCount: Int, align: ScanAlignTable?, config: PaddleOCR.Config) {
            self.hash = hash
            self.documentId = documentId
            self.path = path
            self.pageCount = pageCount
            self.align = align
            self.config = config
        }

        var pending: Int { queue.count + active.count }
    }

    private weak var workspace: WorkspaceManager?
    private var jobs: [String: Job] = [:]
    /// 先给谁：最近插队的书排最前（看着的那本先出），「OCR 全部页」的接在后面。
    private var order: [String] = []
    /// 最近一次出错（按内容哈希；任务跑完了也留着给面板看，下次入队清掉）。
    private var errors: [String: String] = [:]

    init(workspace: WorkspaceManager) {
        self.workspace = workspace
    }

    #if DEBUG
    /// 界面测试：各页开跑的先后（内容哈希, 页）。
    var selfTestStarted: [(String, Int)] = []
    #endif

    // MARK: - 查询

    func progress(contentHash: String) -> Progress? {
        guard let j = jobs[contentHash] else { return nil }
        return Progress(pending: j.pending, stored: j.stored, total: j.pageCount, lastError: errors[contentHash])
    }

    /// 某本书正在后台识别时的进度；没有在跑 → nil。
    func progress(documentId: String) -> Progress? {
        jobs.values.first { $0.documentId == documentId }.flatMap { progress(contentHash: $0.hash) }
    }

    func lastError(contentHash: String) -> String? { errors[contentHash] }

    /// 这一页已经在排队或在跑。
    func isPending(contentHash: String, page: Int) -> Bool {
        guard let j = jobs[contentHash] else { return false }
        return j.queued.contains(page) || j.active.contains(page)
    }

    // MARK: - 入队 / 停止

    /// 识别一本书的若干页（`pages == nil` = 全部页）。`front` = 插到队首（阅读区看到的页）。
    /// 库里已有的页开跑前会跳过。没配引擎 / 找不到文件 / 打不开 → false。
    @discardableResult
    func enqueue(documentId: String, pages: [Int]?, front: Bool) -> Bool {
        guard let job = job(for: documentId) else { return false }
        errors[job.hash] = nil
        let asked = (pages ?? Array(0..<job.pageCount)).filter { $0 >= 0 && $0 < job.pageCount && !job.active.contains($0) }
        // 插队时已在队里排着的（比如「OCR 全部页」排在后面的）也挪到前面；排在队尾的不重复排
        let want = front ? asked : asked.filter { !job.queued.contains($0) }
        if front {
            let moving = Set(want)
            job.queue.removeAll { moving.contains($0) }
            job.queue.insert(contentsOf: want, at: 0)
            order.removeAll { $0 == job.hash }
            order.insert(job.hash, at: 0)
        } else {
            job.queue.append(contentsOf: want)
            if !order.contains(job.hash) { order.append(job.hash) }
        }
        job.queued.formUnion(want)
        changes.send(job.hash)
        pump()
        if job.pending == 0 { finish(job) }
        return true
    }

    /// 停掉一本书的识别（排队的不跑了，在跑的取消；已识别的页留在库里）。
    func cancel(documentId: String) {
        for j in jobs.values where j.documentId == documentId { drop(j) }
    }

    /// 工作区要关库了：全部停掉。
    func cancelAll() {
        for j in Array(jobs.values) { drop(j) }
    }

    // MARK: - 私有

    /// 找到或建好这本书的任务。
    private func job(for documentId: String) -> Job? {
        guard let ws = workspace, let store = ws.store, let config = OCRBackend.current.config,
              let target = Self.fileTarget(documentId: documentId, in: ws, store: store), !target.hash.isEmpty else { return nil }
        if let j = jobs[target.hash] { return j }
        guard let pdf = PDFDocument(url: URL(fileURLWithPath: target.path)) else { return nil }
        let j = Job(hash: target.hash, documentId: documentId, path: target.path, pageCount: pdf.pageCount,
                    align: ws.scanAlign(contentHash: target.hash, pageCount: pdf.pageCount), config: config)
        j.pdf = pdf
        j.stored = (try? store.ocrPageCount(contentHash: target.hash, provider: config.providerID)) ?? 0
        jobs[target.hash] = j
        return j
    }

    /// 这本书现在能读到的文件（工作区内副本优先，同 `WorkspaceManager.openTarget`），**只读**：
    /// 不写「最近打开」——后台识别不算用户打开了它。
    private static func fileTarget(documentId: String, in ws: WorkspaceManager, store: LibraryStore) -> (path: String, hash: String)? {
        var locs = (try? store.locations(documentId: documentId)) ?? []
        locs.sort { $0.inWorkspace && !$1.inWorkspace }
        for l in locs {
            let abs = ws.resolvedPath(l)
            guard FileManager.default.fileExists(atPath: abs) else { continue }
            return (abs, (try? store.variant(id: l.variantId))?.contentHash ?? "")
        }
        return nil
    }

    private func pump() {
        var running = jobs.values.reduce(0) { $0 + $1.active.count }
        while running < maxConcurrent, let job = nextJob() {
            let page = job.queue.removeFirst()
            job.queued.remove(page)
            start(job, page: page)
            running += 1
        }
    }

    /// `order` 里最前面、还有活的那本：插队的（正看着的）先跑完，「OCR 全部页」的几本按先来后到。
    private func nextJob() -> Job? {
        order.lazy.compactMap { self.jobs[$0] }.first { !$0.queue.isEmpty }
    }

    private func start(_ job: Job, page: Int) {
        guard let store = workspace?.store, let pdf = job.pdf else { return }
        job.active.insert(page)
        #if DEBUG
        selfTestStarted.append((job.hash, page))
        #endif
        let hash = job.hash, config = job.config, align = job.align?.page(page)
        job.tasks[page] = Task { [weak self] in
            // 库里已有（别处识别过 / 早先跑过）：跳过，不出图不调接口
            let have = await Task.detached(priority: .utility) {
                (try? store.ocrPage(contentHash: hash, page: page, provider: config.providerID)) != nil
            }.value
            var runs: [TextRun]?, err: String?, size = CGSize.zero
            if !have, !Task.isCancelled {
                let img = await Self.render(pdf: pdf, page: page, align: align)
                if let img {
                    size = CGSize(width: img.width, height: img.height)
                    do { runs = try await Self.recognizer(img, config) } catch { err = error.localizedDescription }
                }
            }
            self?.pageFinished(hash: hash, page: page, runs: runs, error: err, size: size)
        }
    }

    private func pageFinished(hash: String, page: Int, runs: [TextRun]?, error: String?, size: CGSize) {
        guard let job = jobs[hash], job.active.contains(page) else { return }   // 停掉了：结果不要
        job.active.remove(page)
        job.tasks.removeValue(forKey: page)
        if let runs {
            save(job, page: page, runs: runs, size: size)
            pageDone.send(PageResult(contentHash: hash, page: page, runs: runs))
        } else if let error {
            errors[hash] = error
        }
        changes.send(hash)
        pump()
        if job.pending == 0 { finish(job) }
    }

    private func save(_ job: Job, page: Int, runs: [TextRun], size: CGSize) {
        guard let store = workspace?.store,
              let data = try? JSONEncoder().encode(OCRPagePayload(w: Double(size.width), h: Double(size.height), runs: runs)) else { return }
        try? store.upsertOCRPage(OCRPage(contentHash: job.hash, page: page, provider: job.config.providerID,
                                         payload: data, lang: nil, createdAt: Date()))
        job.stored = (try? store.ocrPageCount(contentHash: job.hash, provider: job.config.providerID)) ?? job.stored + 1
    }

    /// 没有活了：放掉那份 PDF（文件不再被打开着，移动硬盘弹得出去），任务摘掉。
    private func finish(_ job: Job) {
        guard jobs[job.hash] === job, job.pending == 0 else { return }
        job.pdf = nil
        jobs.removeValue(forKey: job.hash)
        order.removeAll { $0 == job.hash }
        changes.send(job.hash)
    }

    private func drop(_ job: Job) {
        for t in job.tasks.values { t.cancel() }
        job.tasks = [:]
        job.queue = []
        job.queued = []
        job.active = []
        job.pdf = nil
        jobs.removeValue(forKey: job.hash)
        order.removeAll { $0 == job.hash }
        changes.send(job.hash)
    }

    private static func render(pdf: PDFDocument, page: Int, align: PageAlign?) async -> CGImage? {
        await withCheckedContinuation { cont in
            renderQueue.async {
                cont.resume(returning: pdf.page(at: page).flatMap {
                    PageBitmap.render(page: $0, pixelWidth: renderWidth, align: align)
                })
            }
        }
    }
}
