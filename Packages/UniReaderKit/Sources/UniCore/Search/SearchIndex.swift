import Foundation
import CryptoKit
import UniStore
import UniSync

/// 全工作区搜索的索引（`SEARCH-PLAN.md`，用户 2026-11-12「把搜索这块整体都强化下」）。
///
/// - **放哪**：`~/Library/Application Support/UniReader/SearchIndex/<workspace_id>.sqlite`，单独一个库。
///   🔴 不进 `library.sqlite`：那个库每次备份 / 建镜像都整库 `VACUUM INTO`，同步也按白名单走表；索引是**派生数据**，
///   随时能重建，没必要跟着备份、同步，也不该变成三端（Mac / 安卓 / 服务器）的表结构契约。删了它只是下次搜索重建。
/// - **索引什么**：PDF 每页文字（OCR 优先、没 OCR 的页用 PDF 自带文字，与 `read_pages` 同一套）、Markdown 笔记（按标题 / 段落切块，带起始行号）、
///   批注（文字笔记的原文 + 正文、高亮原文、书签名、图片笔记说明）、习题（题干 / 选项 / 答案 / 解析 / 笔记 / 标签）、Agent 上下文。
/// - **怎么查**：块的文字归一化（`SearchText.normalize`：去空白、小写、全角变半角）后进 FTS5 trigram 索引；
///   三个字及以上的词走索引，一两个字的词退回 `LIKE`（trigram 至少要三个字）。候选在 Swift 里按 `SearchText.score` 排。
/// - **何时更新**：每次搜索前增量对一遍（每个来源有一个「指纹」：PDF = 当前版本 hash + OCR 引擎 + OCR 缓存戳，笔记 = 文件修改时间 + 大小，
///   批注 / 习题 / 上下文 = 条数 + 最新修改时间），只重建变了的。第一次建整库可能要一阵子：搜索最多等 `budget` 秒，
///   没建完就先用已有的结果并如实报告，后台接着建。
public actor SearchIndex {

    // MARK: - 实例（一个工作区一个）

    private static let lock = NSLock()
    nonisolated(unsafe) private static var instances: [String: SearchIndex] = [:]

    public static func shared(workspaceID: String) throws -> SearchIndex {
        lock.lock(); defer { lock.unlock() }
        if let i = instances[workspaceID] { return i }
        let i = try SearchIndex(workspaceID: workspaceID)
        instances[workspaceID] = i
        return i
    }

    /// 测试用：把索引放进临时目录，别写进真的 Application Support。
    public nonisolated(unsafe) static var testRoot: URL?

    public static var root: URL {
        let url = testRoot ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("UniReader/SearchIndex", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// 表结构版本：改了切块 / 归一化规则就加一，旧库整个丢掉重建。
    public static let schemaVersion = "4"

    public let db: SQLiteDB
    public let path: URL
    public let workspaceID: String

    private init(workspaceID: String) throws {
        self.workspaceID = workspaceID
        let safe = workspaceID.replacingOccurrences(of: "/", with: "_")
        path = Self.root.appendingPathComponent(safe + ".sqlite")
        db = try SQLiteDB(path: path.path)
        let v = try? db.metaValue("schema")
        if v != Self.schemaVersion {
            try db.exec("""
            DROP TRIGGER IF EXISTS chunk_ai; DROP TRIGGER IF EXISTS chunk_ad; DROP TABLE IF EXISTS chunk_fts; DROP TABLE IF EXISTS chunk; DROP TABLE IF EXISTS source; DROP TABLE IF EXISTS meta;
            DROP TABLE IF EXISTS vec; DROP TABLE IF EXISTS edge;
            """)
        }
        try db.exec("""
        CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS source(key TEXT PRIMARY KEY, stamp TEXT NOT NULL, title TEXT NOT NULL DEFAULT '');
        CREATE TABLE IF NOT EXISTS chunk(
            id INTEGER PRIMARY KEY AUTOINCREMENT, source TEXT NOT NULL, kind TEXT NOT NULL, owner TEXT NOT NULL,
            sub TEXT NOT NULL DEFAULT '', page INTEGER, line INTEGER, title TEXT NOT NULL, heading TEXT NOT NULL DEFAULT '',
            body TEXT NOT NULL, norm TEXT NOT NULL, title_norm TEXT NOT NULL DEFAULT '');
        CREATE INDEX IF NOT EXISTS chunk_source ON chunk(source);
        CREATE VIRTUAL TABLE IF NOT EXISTS chunk_fts USING fts5(norm, content='chunk', content_rowid='id', tokenize='trigram');
        CREATE TRIGGER IF NOT EXISTS chunk_ai AFTER INSERT ON chunk BEGIN
            INSERT INTO chunk_fts(rowid, norm) VALUES (new.id, new.norm); END;
        CREATE TRIGGER IF NOT EXISTS chunk_ad AFTER DELETE ON chunk BEGIN
            INSERT INTO chunk_fts(chunk_fts, rowid, norm) VALUES ('delete', old.id, old.norm); END;
        CREATE TABLE IF NOT EXISTS vec(chunk_id INTEGER PRIMARY KEY, model TEXT NOT NULL, v BLOB NOT NULL);
        CREATE TABLE IF NOT EXISTS edge(
            id INTEGER PRIMARY KEY, source TEXT NOT NULL, from_kind TEXT NOT NULL, from_owner TEXT NOT NULL,
            from_sub TEXT NOT NULL DEFAULT '', from_page INTEGER, from_line INTEGER,
            kind TEXT NOT NULL, target TEXT NOT NULL, raw TEXT NOT NULL, context TEXT NOT NULL DEFAULT '');
        CREATE INDEX IF NOT EXISTS edge_source ON edge(source);
        INSERT OR REPLACE INTO meta(key, value) VALUES ('schema', '\(Self.schemaVersion)');
        """)
    }

    // MARK: - 来源

    /// 一个要索引的来源：`key` 唯一（`pdf:<文档 id>` / `md:<note key>` / `ann:<文档 id>` / `ex:all` / `ctx:all`），
    /// `stamp` 变了才重建；`load` 在建的时候才调（读 OCR、读文件这些慢活都在它里面）。
    public struct Source: Sendable {
        public let key: String
        public let title: String
        /// 指纹（在索引自己的线程上算：可能要查库 / 看文件，别占主线程）。
        public let stamp: @Sendable () -> String
        public let load: @Sendable () async -> Loaded

        public init(key: String, title: String, stamp: @escaping @Sendable () -> String, loadAll: @escaping @Sendable () async -> Loaded) {
            self.key = key; self.title = title; self.stamp = stamp; self.load = loadAll
        }
        /// 只有文字块、没有链接的来源（PDF 页、习题、上下文）。
        public init(key: String, title: String, stamp: @escaping @Sendable () -> String, load: @escaping @Sendable () async -> [Chunk]) {
            self.init(key: key, title: title, stamp: stamp, loadAll: { Loaded(chunks: await load()) })
        }
    }

    /// 一个来源读出来的东西：文字块，加上里面的链接（笔记、批注才有，`KNOWLEDGE-LINKS-PLAN.md §4`）。
    public struct Loaded: Sendable {
        public var chunks: [Chunk]
        public var edges: [Edge] = []

        public init(chunks: [Chunk], edges: [Edge] = []) { self.chunks = chunks; self.edges = edges }
    }

    /// 正文里的一处链接（原样记，读的时候再按当前的笔记 / 书单解析——改名、导入新书之后不用重建）。
    public struct Edge: Sendable, Equatable {
        public var fromKind: String        // markdown / annotation
        public var fromOwner: String       // note key / 文档 id
        public var fromSub: String = ""    // 批注 id
        public var fromPage: Int? = nil    // 批注所在页（0 起）
        public var fromLine: Int? = nil    // 笔记里的行（1 起）
        public var kind: String            // wiki / url
        public var target: String          // `[[ ]]` 里的整串 / 整条链接
        public var raw: String
        public var context: String

        public init(fromKind: String, fromOwner: String, fromSub: String = "", fromPage: Int? = nil, fromLine: Int? = nil,
                    kind: String, target: String, raw: String, context: String) {
            self.fromKind = fromKind; self.fromOwner = fromOwner; self.fromSub = fromSub; self.fromPage = fromPage
            self.fromLine = fromLine; self.kind = kind; self.target = target; self.raw = raw; self.context = context
        }
    }

    /// 块的种类（清理方案 T8 / MS B11：原来 Swift 里到处手拼字符串）。🔴 `rawValue` 存在索引库里、也是 MCP `search` 的 `kind`，只加不改。
    public enum Kind: String, CaseIterable, Sendable {
        case pdf, markdown, annotation, exercise, context, memory, conversation
    }

    /// 来源的种类：来源键是 `<rawValue>:<id>`（`pdf:<文档 id>`、`md:<笔记>`…，MS B11）。🔴 来源键存在索引库里，`rawValue` 只加不改。
    public enum SourceKind: String, CaseIterable, Sendable {
        case pdf, ann, md, ex, ctx, mem, conv
        public var prefix: String { rawValue + ":" }
        public func key(_ id: String) -> String { prefix + id }
        public static func of(_ key: String) -> SourceKind? { allCases.first { key.hasPrefix($0.prefix) } }
    }

    public struct Chunk: Sendable {
        public var kind: String          // `Kind.rawValue`（存库是字符串）
        public var owner: String         // 文档 id / note key / 习题 id / 上下文 id
        public var sub: String = ""      // 批注 id；批注种类放在 heading 里
        public var page: Int? = nil      // 0 起
        public var line: Int? = nil      // 1 起
        public var title: String
        public var heading: String = ""
        public var body: String

        public init(kind: String, owner: String, sub: String = "", page: Int? = nil, line: Int? = nil,
                    title: String, heading: String = "", body: String) {
            self.kind = kind; self.owner = owner; self.sub = sub; self.page = page; self.line = line
            self.title = title; self.heading = heading; self.body = body
        }
        public init(_ kind: Kind, owner: String, sub: String = "", page: Int? = nil, line: Int? = nil,
                    title: String, heading: String = "", body: String) {
            self.init(kind: kind.rawValue, owner: owner, sub: sub, page: page, line: line, title: title, heading: heading, body: body)
        }
    }

    public struct Progress: Sendable {
        public var total = 0
        public var done = 0
        public var building = false
        public var lastError: String?
    }

    public private(set) var progress = Progress()
    private var running: Task<Void, Never>?
    private var pendingSources: [Source]?
    private var edgeCache: [Edge]?
    /// 笔记与批注那一路（「关联」用）：单独跑，**不排在全量后面**。
    private var linksRunning: Task<Void, Never>?
    private var linksPending: (sources: [Source], prefixes: [String])?

    /// 把索引对到给定的来源清单：删掉清单里没有的、重建指纹变了的。正在建就排队（只留最新一份清单）。
    /// 返回在 `budget` 秒内有没有建完（没建完后台接着建）。
    public func refresh(_ sources: [Source], budget: TimeInterval, embedder: EmbeddingProvider? = nil) async -> Bool {
        pendingSources = sources
        self.embedder = embedder
        if embedder == nil { embedding?.cancel() }   // 设置里关掉了语义搜索：正在算的向量停下
        if running == nil { startNext() }
        return await waitIdle(budget: budget, links: false)
    }

    /// 等到那一路空下来（期限内）。一轮建完时若别的调用者又排了一份清单，会紧接着开下一轮——接着等它，
    /// 不然几个搜索同时来时互相把对方判成「还没建完」（回话里出现「0 of 0 sources done」，2026-11-14 实测）。
    private func waitIdle(budget: TimeInterval, links: Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(budget)
        while let task = links ? linksRunning : running {
            let left = deadline.timeIntervalSinceNow
            guard left > 0, await Self.wait(task, budget: left) else { return false }
        }
        return true
    }

    /// 只对这几类来源（`md:` / `ann:`）对账，不删别的前缀的来源；**与全量那轮各跑各的**。
    ///
    /// 🔴 2026-11-12 用户报「批注里引用了，关联列表看不到」：输入 `[[` 的候选为了按正文搜启动了全量建索引（几本几百页的书要好一阵），
    /// 原先这一路排在它后面、等 3 秒就放弃，关联页拿到的是旧链接、之后又没人叫它重取。笔记与批注很轻，单独跑；
    /// 两路都写同一张表（actor 里串行），全量那轮按它开头算的旧指纹再写一遍同一来源也无妨（内容是读时的新内容，下一次对账再补指纹）。
    public func refreshLinks(_ sources: [Source], prefixes: [String], budget: TimeInterval) async -> Bool {
        linksPending = (sources.filter { s in prefixes.contains { s.key.hasPrefix($0) } }, prefixes)
        if linksRunning == nil { startLinks() }
        return await waitIdle(budget: budget, links: true)
    }

    private static func wait(_ task: Task<Void, Never>, budget: TimeInterval) async -> Bool {
        await withTaskGroup(of: Bool.self) { group -> Bool in
            group.addTask { await task.value; return true }
            group.addTask { try? await Task.sleep(nanoseconds: UInt64(max(0, budget) * 1e9)); return false }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
    }

    private func startLinks() {
        guard let p = linksPending else { linksRunning = nil; return }
        linksPending = nil
        linksRunning = Task { [weak self] in
            await self?.sync(p.sources, prefixes: p.prefixes, tracked: false)
            await self?.finishLinks()
        }
    }

    private func finishLinks() {
        linksRunning = nil
        if linksPending != nil { startLinks() }
    }

    private func startNext() {
        guard let sources = pendingSources else { running = nil; return }
        pendingSources = nil
        running = Task { [weak self] in
            await self?.sync(sources)
            await self?.finishRun()
        }
    }

    private func finishRun() {
        running = nil
        if pendingSources != nil { startNext() } else {
            progress.building = false
            startEmbedding()
        }
    }

    // MARK: - 向量（语义搜索，`SEARCH-PLAN.md §5`）

    private var embedder: EmbeddingProvider?
    private var embedding: Task<Void, Never>?
    public struct EmbedProgress: Sendable { public var done = 0; public var total = 0; public var running = false; public var lastError: String? }
    public private(set) var embedProgress = EmbedProgress()
    /// 内存里的向量（按模型分）：ids 与 flat（ids.count × dim 个 Int8）一一对应。向量一变就作废重读。
    private var vecCache: [String: (ids: [Int64], dim: Int, flat: [Int8])]?

    /// 块一般不到 500 字；再长的截到 1500 字（本机模型另按 1024 个 token 截）。
    private static func embedInput(_ body: String) -> String {
        String(body.prefix(1500))
    }

    private func startEmbedding() {
        guard let e = embedder, embedding == nil else { return }
        embedProgress.running = true   // 排上就算在跑：等任务真开始才设的话，机器忙时问进度会以为已经算完了
        embedding = Task { [weak self] in
            await self?.embedAll(e)
            await self?.embeddingDone()
        }
    }

    private func embeddingDone() {
        embedding = nil
        embedProgress.running = false
    }

    private func embedAll(_ e: EmbeddingProvider) async {
        // 换了模型：别的模型算的向量全部作废（含 2026-11-14 去掉的系统模型的 system-cjk / system-latn）
        try? db.run("DELETE FROM vec WHERE model <> ?", [.text(e.modelID)])
        try? db.run("DELETE FROM vec WHERE chunk_id NOT IN (SELECT id FROM chunk)")
        let total = ((try? db.query("SELECT COUNT(*) AS n FROM chunk"))?.first?["n"] as? Int64).map(Int.init) ?? 0
        var done = ((try? db.query("SELECT COUNT(*) AS n FROM vec"))?.first?["n"] as? Int64).map(Int.init) ?? 0
        embedProgress = EmbedProgress(done: done, total: total, running: true, lastError: nil)
        let batch = 32
        while !Task.isCancelled {
            // 由短到长取：同一批长度相近，本机模型补齐浪费最少
            let rows = (try? db.query("SELECT id, body FROM chunk WHERE id NOT IN (SELECT chunk_id FROM vec) ORDER BY length(body), id LIMIT \(batch)")) ?? []
            guard !rows.isEmpty else { break }
            let ids = rows.compactMap { $0["id"] as? Int64 }
            let texts = rows.map { Self.embedInput($0["body"] as? String ?? "") }
            do {
                let vs = try await e.embed(texts)
                try db.transaction {
                    for (id, v) in zip(ids, vs) {
                        try db.run("INSERT OR REPLACE INTO vec(chunk_id, model, v) VALUES (?,?,?)",
                                   [.int(id), .text(v.model), .blob(VectorMath.quantize(v.vector))])
                    }
                }
                done += ids.count
                embedProgress.done = done
                vecCache = nil
            } catch {
                embedProgress.lastError = error.localizedDescription
                break   // 接口出错（没网 / 密钥不对）：停下，下次搜索再接着算
            }
        }
    }

    private func loadVectors() -> [String: (ids: [Int64], dim: Int, flat: [Int8])] {
        if let vecCache { return vecCache }
        var out: [String: (ids: [Int64], dim: Int, flat: [Int8])] = [:]
        let rows = (try? db.query("SELECT chunk_id, model, v FROM vec")) ?? []
        for r in rows {
            guard let id = r["chunk_id"] as? Int64, let m = r["model"] as? String, let d = r["v"] as? Data else { continue }
            var e = out[m] ?? ([], d.count, [])
            guard d.count == e.dim else { continue }
            e.ids.append(id)
            d.withUnsafeBytes { e.flat.append(contentsOf: $0.bindMemory(to: Int8.self)) }
            out[m] = e
        }
        vecCache = out
        return out
    }

    /// 语义搜索：查询向量与每块的向量比（同一模型才比），取最像的 `k` 块，再按筛选条件过一遍。
    public func semantic(_ query: [(model: String, vector: [Float])], filter: Filter, limit: Int, k: Int = 300) -> [Hit] {
        let all = loadVectors()
        var scored: [(Int64, Double)] = []
        for (model, qv) in query {
            guard let e = all[model], e.dim == qv.count, e.dim > 0 else { continue }
            let q = qv.map { Int8(max(-127, min(127, ($0 * 127).rounded()))) }
            e.flat.withUnsafeBufferPointer { buf in
                for (i, id) in e.ids.enumerated() {
                    let row = UnsafeBufferPointer(rebasing: buf[(i * e.dim)..<((i + 1) * e.dim)])
                    scored.append((id, Double(VectorMath.dot(q, row)) / (127 * 127)))
                }
            }
        }
        scored.sort { $0.1 > $1.1 }
        var best: [Int64: Double] = [:]
        for (id, s) in scored.prefix(k * 2) where best[id] == nil { best[id] = s }
        let ids = Array(best.keys)
        guard !ids.isEmpty else { return [] }
        let rows = fetch(ids: ids, filter: filter)
        var hits = rows.map { r -> Hit in var h = r.hit; h.score = best[h.chunkID] ?? 0; return h }
        hits.sort { $0.score > $1.score }
        return Self.dedupe(hits, limit: limit)
    }

    // MARK: - 看索引里有什么（设置 › 搜索 ›「查看索引内容」窗口，`SearchIndexWindow.swift`）

    public struct SourceSummary: Sendable { public let key: String; public let title: String; public let chunks: Int; public let vectors: Int }
    public struct ChunkSummary: Sendable { public let page: Int?; public let line: Int?; public let heading: String; public let body: String; public let hasVector: Bool }

    /// 每个来源：块数、已算向量的块数。
    public func sourceSummaries() -> [SourceSummary] {
        let rows = (try? db.query("""
        SELECT s.key AS key, s.title AS title, COUNT(c.id) AS n, COUNT(v.chunk_id) AS nv
        FROM source s LEFT JOIN chunk c ON c.source = s.key LEFT JOIN vec v ON v.chunk_id = c.id
        GROUP BY s.key ORDER BY s.title
        """)) ?? []
        return rows.compactMap { r in
            guard let k = r["key"] as? String else { return nil }
            return SourceSummary(key: k, title: r["title"] as? String ?? "", chunks: Int(r["n"] as? Int64 ?? 0), vectors: Int(r["nv"] as? Int64 ?? 0))
        }
    }

    /// 一个来源的块（按页 / 行 / 编号排），正文截前 `bodyChars` 字。
    public func chunkSummaries(source: String, bodyChars: Int = 120) -> [ChunkSummary] {
        let rows = (try? db.query("""
        SELECT c.page AS page, c.line AS line, c.heading AS heading, substr(c.body, 1, ?) AS body, v.chunk_id IS NOT NULL AS hv
        FROM chunk c LEFT JOIN vec v ON v.chunk_id = c.id WHERE c.source = ? ORDER BY c.page, c.line, c.id
        """, [.int(Int64(bodyChars)), .text(source)])) ?? []
        return rows.map { r in
            ChunkSummary(page: (r["page"] as? Int64).map(Int.init), line: (r["line"] as? Int64).map(Int.init),
                         heading: r["heading"] as? String ?? "", body: r["body"] as? String ?? "", hasVector: (r["hv"] as? Int64 ?? 0) != 0)
        }
    }

    // MARK: - 导出给服务器（`SEMANTIC-SYNC-PLAN.md §3`：按正文内容寻址）

    /// 本机模型算的全部块向量，键 = SHA-256(块正文 UTF-8)，同一段正文只留一份。
    /// `complete` = 索引建完、没有排队的来源、每块都有向量、上次没出错——只有这时才许让服务器清理孤儿。
    public struct VectorExport: Sendable {
        public let model: String
        public let dim: Int
        public let entries: [SyncWire.VecEntry]
        public let complete: Bool
    }

    private var vectorsComplete: Bool {
        guard running == nil, pendingSources == nil, !progress.building, embedding == nil,
              embedProgress.lastError == nil else { return false }
        let missing = (try? db.query("SELECT COUNT(*) AS n FROM chunk WHERE id NOT IN (SELECT chunk_id FROM vec)"))?.first?["n"] as? Int64
        return missing == 0
    }

    /// 便宜的指纹（每分钟问一次）：变了才值得对账上传。只看本机模型（`local|…`）的向量；没有 = nil。
    public func vectorSignature() -> String? {
        guard let r = (try? db.query("""
            SELECT model, COUNT(*) AS n, MAX(chunk_id) AS m FROM vec WHERE model LIKE 'local|%' GROUP BY model
            """))?.first, let model = r["model"] as? String else { return nil }
        return "\(model)|\(r["n"] as? Int64 ?? 0)|\(r["m"] as? Int64 ?? 0)|\(vectorsComplete)"
    }

    public func vectorExport() -> VectorExport? {
        let rows = (try? db.query("""
            SELECT c.body AS body, v.model AS model, v.v AS v FROM chunk c JOIN vec v ON v.chunk_id = c.id
            WHERE v.model LIKE 'local|%'
            """)) ?? []
        guard let model = rows.first?["model"] as? String, let dim = (rows.first?["v"] as? Data)?.count, dim > 0 else { return nil }
        var seen = Set<Data>(), entries: [SyncWire.VecEntry] = []
        entries.reserveCapacity(rows.count)
        for r in rows {
            guard r["model"] as? String == model, let v = r["v"] as? Data, v.count == dim else { continue }
            let h = Data(SHA256.hash(data: Data((r["body"] as? String ?? "").utf8)))
            if seen.insert(h).inserted { entries.append(.init(hash: h, v: v)) }
        }
        return VectorExport(model: model, dim: dim, entries: entries, complete: vectorsComplete)
    }

#if DEBUG
    /// 自测用（App 的自测 `serverVectors`）：给每个块写一条「本机模型」标签的假向量（由块号算出、`dim` 维），
    /// 模拟本机模型算完的样子——自测副本里没有本机模型（要另下上 GB）。返回写了几条。
    public func selfTestFakeLocalVectors(dim: Int) throws -> Int {
        let ids = ((try? db.query("SELECT id FROM chunk")) ?? []).compactMap { $0["id"] as? Int64 }
        try db.transaction {
            for id in ids {
                let v = (0..<dim).map { k in Float((id &* 31 &+ Int64(k)) % 97) / 97 - 0.5 }
                try db.run("INSERT OR REPLACE INTO vec(chunk_id, model, v) VALUES (?,?,?)",
                           [.int(id), .text("local|selftest"), .blob(VectorMath.quantize(v))])
            }
        }
        return ids.count
    }
#endif

    /// 向量用的模型（库里存的那个；没有 = nil）。
    public var vectorModel: String? { (try? db.query("SELECT model FROM vec LIMIT 1"))?.first?["model"] as? String }

    public var vectorCount: Int { ((try? db.query("SELECT COUNT(*) AS n FROM vec"))?.first?["n"] as? Int64).map(Int.init) ?? 0 }

    /// 两路结果合并（倒数排名融合，k = 60）：两边都靠前的最靠前，只在一边出现的也留着。
    /// `keywordWeight`：关键词那路的分量。关键词退回到「任一词」（`relaxed`）时传 0.5——那时多半只对上一个泛泛的词
    /// （「选一个基准 分成两部分 排序」只对上「排序」，满屏泛泛的排序题把向量找到的快速排序挤到第 4，2026-11-14 实测），
    /// 只在关键词那边的排到只在向量那边的后面，两边都有的仍最靠前。
    public static func fuse(keyword: [Hit], semantic: [Hit], limit: Int, keywordWeight: Double = 1) -> [Hit] {
        func key(_ h: Hit) -> String { h.groupKey }
        var score: [String: Double] = [:], pick: [String: Hit] = [:]
        for (i, h) in keyword.enumerated() { let k = key(h); score[k, default: 0] += keywordWeight / (60 + Double(i + 1)); pick[k] = pick[k] ?? h }
        for (i, h) in semantic.enumerated() { let k = key(h); score[k, default: 0] += 1 / (60 + Double(i + 1)); pick[k] = pick[k] ?? h }
        return score.sorted { $0.value > $1.value }.prefix(limit).compactMap { kv in
            pick[kv.key].map { var h = $0; h.score = kv.value; return h }
        }
    }

    /// `prefixes` 非 nil = 部分对账（只删这几类里没了的来源）；`tracked` = 记进 `progress`（只有全量那路记）。
    private func sync(_ sources: [Source], prefixes: [String]? = nil, tracked: Bool = true) async {
        let have = Dictionary(((try? db.query("SELECT key, stamp FROM source")) ?? []).compactMap { r -> (String, String)? in
            guard let k = r["key"] as? String, let s = r["stamp"] as? String else { return nil }
            return (k, s)
        }, uniquingKeysWith: { a, _ in a })
        let wanted = Set(sources.map(\.key))
        var linksChanged = false
        for k in have.keys where !wanted.contains(k) && (prefixes?.contains { k.hasPrefix($0) } ?? true) {
            remove(source: k)
            if Self.carriesLinks(k) { linksChanged = true }
        }
        // 轻的先做（笔记、批注、习题、上下文），整本书的文字最后：先让「关联」与笔记搜索可用
        let todo = sources.map { ($0, $0.stamp()) }.filter { have[$0.0.key] != $0.1 }
            .sorted { Self.cost($0.0.key) < Self.cost($1.0.key) }
        if tracked { progress = Progress(total: todo.count, done: 0, building: !todo.isEmpty, lastError: nil) }
        for (s, stamp) in todo {
            let loaded = await s.load()
            write(s, stamp: stamp, loaded)
            if tracked { progress.done += 1 }
            if Self.carriesLinks(s.key) { linksChanged = true }
        }
        if linksChanged { announceLinksChanged() }
    }

    private static func cost(_ key: String) -> Int { SourceKind.of(key) == .pdf ? 1 : 0 }
    private static func carriesLinks(_ key: String) -> Bool { [.md, .ann].contains(SourceKind.of(key)) }

    /// 笔记 / 批注的链接变了：告诉「关联」面板重取（`userInfo["workspace"]` = 本索引的工作区身份）。
    private func announceLinksChanged() {
        let id = workspaceID
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .searchIndexLinksChanged, object: nil, userInfo: ["workspace": id])
        }
    }

    private func remove(source key: String) {
        edgeCache = nil
        try? db.run("DELETE FROM edge WHERE source=?", [.text(key)])
        try? db.run("DELETE FROM vec WHERE chunk_id IN (SELECT id FROM chunk WHERE source=?)", [.text(key)])
        try? db.run("DELETE FROM chunk WHERE source=?", [.text(key)])
        try? db.run("DELETE FROM source WHERE key=?", [.text(key)])
    }

    private func write(_ s: Source, stamp: String, _ loaded: Loaded) {
        let chunks = loaded.chunks
        edgeCache = nil
        do {
            try db.transaction {
                try db.run("DELETE FROM edge WHERE source=?", [.text(s.key)])
                for e in loaded.edges {
                    try db.run("""
                    INSERT INTO edge(source, from_kind, from_owner, from_sub, from_page, from_line, kind, target, raw, context)
                    VALUES (?,?,?,?,?,?,?,?,?,?)
                    """, [.text(s.key), .text(e.fromKind), .text(e.fromOwner), .text(e.fromSub),
                          e.fromPage.map { .int(Int64($0)) } ?? .null, e.fromLine.map { .int(Int64($0)) } ?? .null,
                          .text(e.kind), .text(e.target), .text(e.raw), .text(e.context)])
                }
                // 正文没变的块留着原来的向量（按正文对上，搬到新块上）：习题整个工作区一个来源，改一道题就整批重建，
                // 不留的话 2500 多块向量全部重算（本机模型要两分钟 GPU 满载，2026-11-14 实测撞到）
                try db.exec("CREATE TEMP TABLE IF NOT EXISTS keep_vec(body TEXT PRIMARY KEY, model TEXT NOT NULL, v BLOB NOT NULL); DELETE FROM keep_vec;")
                try db.run("""
                INSERT OR IGNORE INTO keep_vec(body, model, v)
                SELECT c.body, v.model, v.v FROM chunk c JOIN vec v ON v.chunk_id = c.id WHERE c.source=?
                """, [.text(s.key)])
                try db.run("DELETE FROM vec WHERE chunk_id IN (SELECT id FROM chunk WHERE source=?)", [.text(s.key)])
                try db.run("DELETE FROM chunk WHERE source=?", [.text(s.key)])
                for c in chunks {
                    let norm = SearchText.normalize(c.body)
                    guard !norm.isEmpty else { continue }
                    try db.run("""
                    INSERT INTO chunk(source, kind, owner, sub, page, line, title, heading, body, norm, title_norm)
                    VALUES (?,?,?,?,?,?,?,?,?,?,?)
                    """, [.text(s.key), .text(c.kind), .text(c.owner), .text(c.sub),
                          c.page.map { .int(Int64($0)) } ?? .null, c.line.map { .int(Int64($0)) } ?? .null,
                          .text(c.title), .text(c.heading), .text(c.body), .text(norm),
                          .text(SearchText.normalize(c.title + " " + c.heading))])
                }
                try db.run("""
                INSERT OR IGNORE INTO vec(chunk_id, model, v)
                SELECT c.id, k.model, k.v FROM chunk c JOIN keep_vec k ON k.body = c.body WHERE c.source=?
                """, [.text(s.key)])
                try db.exec("DELETE FROM keep_vec;")
                try db.run("INSERT OR REPLACE INTO source(key, stamp, title) VALUES (?,?,?)", [.text(s.key), .text(stamp), .text(s.title)])
            }
            vecCache = nil
        } catch {
            progress.lastError = "\(s.title): \(error)"
        }
    }

    /// 整个丢掉（设置里「重建搜索索引」、或表坏了）。下次搜索从头建。
    public func reset() {
        embedding?.cancel()
        vecCache = nil
        edgeCache = nil
        try? db.exec("DELETE FROM vec; DELETE FROM chunk; DELETE FROM source; DELETE FROM edge;")
        try? db.exec("INSERT INTO chunk_fts(chunk_fts) VALUES ('rebuild');")
    }

    /// 全部链接（笔记、批注里的），有改动才重读。
    public func allEdges() -> [Edge] {
        if let edgeCache { return edgeCache }
        let rows = (try? db.query("SELECT from_kind, from_owner, from_sub, from_page, from_line, kind, target, raw, context FROM edge")) ?? []
        let out = rows.map { r in
            Edge(fromKind: r["from_kind"] as? String ?? "", fromOwner: r["from_owner"] as? String ?? "",
                 fromSub: r["from_sub"] as? String ?? "", fromPage: (r["from_page"] as? Int64).map(Int.init),
                 fromLine: (r["from_line"] as? Int64).map(Int.init), kind: r["kind"] as? String ?? "",
                 target: r["target"] as? String ?? "", raw: r["raw"] as? String ?? "", context: r["context"] as? String ?? "")
        }
        edgeCache = out
        return out
    }

    public var stats: (sources: Int, chunks: Int) {
        let s = (try? db.query("SELECT COUNT(*) AS n FROM source"))?.first?["n"] as? Int64 ?? 0
        let c = (try? db.query("SELECT COUNT(*) AS n FROM chunk"))?.first?["n"] as? Int64 ?? 0
        return (Int(s), Int(c))
    }

    // MARK: - 查

    public struct Filter: Sendable {
        public var kinds: Set<String> = []          // 空 = 全部
        public var owners: Set<String> = []         // 文档 id（pdf / annotation / exercise 的所属文档）；空 = 不限
        public var notePrefix: String? = nil        // markdown：note key 前缀（`<源 id>:<目录>/`）

        public init(kinds: Set<String> = [], owners: Set<String> = [], notePrefix: String? = nil) {
            self.kinds = kinds; self.owners = owners; self.notePrefix = notePrefix
        }
    }

    public struct Hit: Sendable {
        var chunkID: Int64
        public var kind: String
        /// 种类（认不出的旧行 = nil）。
        public var chunkKind: Kind? { Kind(rawValue: kind) }
        /// 「同一处」：PDF 同一页、批注同一条、习题 / 上下文同一份、笔记 / 记忆 / 对话同一行。两路合并（`fuse`）与
        /// 去重（`dedupe`）共用（MS B10：原来各写一份、拼出的字符串还不一样）。
        var groupKey: String {
            switch chunkKind {
            case .pdf?: return "pdf|\(owner)|\(page ?? -1)"
            case .annotation?: return "annotation|\(sub)"
            case .exercise?, .context?: return "\(kind)|\(owner)"
            default: return "\(kind)|\(owner)|\(line ?? -1)"
            }
        }
        public var owner: String
        public var sub: String
        public var page: Int?
        public var line: Int?
        public var title: String
        public var heading: String
        public var body: String
        public var score: Double
        public var docID: String?       // 批注 / 习题所属文档（owner 不是文档 id 的那些）
    }

    /// 关键词搜索。`all` = 所有词都要出现；没有结果且不止一个词时自动退回「任一词」（`relaxed` = true）。
    /// 关键词那一路的结果：命中、规整后的词、是否放宽成「任一词」、看过的候选数。
    public typealias KeywordHits = (hits: [Hit], terms: [String], relaxed: Bool, candidates: Int)

    public func keyword(_ query: String, filter: Filter, limit: Int, candidateCap: Int = 4000) -> KeywordHits {
        let terms = SearchText.terms(query)
        // limit ≤ 0 = 不要关键词结果：候选查询也不跑（原来照查最多 4000 行、`dedupe` 还漏出 1 条，P0-24）
        guard !terms.isEmpty, limit > 0 else { return ([], terms, false, 0) }
        var rows = candidates(terms: terms, all: true, filter: filter, cap: candidateCap)
        var relaxed = false
        if rows.isEmpty, terms.count > 1 {
            rows = candidates(terms: terms, all: false, filter: filter, cap: candidateCap)
            relaxed = true
        }
        // 每个词都要真的出现（正文或标题）：短词那路查的是正文、标题各一遍，这里统一核实一次
        if !relaxed {
            rows = rows.filter { r in terms.allSatisfy { r.norm.contains($0) || r.titleNorm.contains($0) } }
        }
        var df: [String: Int] = [:]
        for r in rows { for t in terms where r.norm.contains(t) { df[t, default: 0] += 1 } }
        var hits = rows.map { r -> Hit in
            var h = r.hit
            h.score = SearchText.score(norm: r.norm, titleNorm: r.titleNorm, terms: terms, df: df, n: rows.count)
            return h
        }.filter { $0.score > 0 }
        hits.sort { $0.score > $1.score }
        return (Self.dedupe(hits, limit: limit), terms, relaxed, rows.count)
    }

    /// PDF 同一页、笔记同一段只留分最高的一块（块是为了语义检索切小的，结果按页 / 段给人看）。
    static func dedupe(_ hits: [Hit], limit: Int) -> [Hit] {
        var seen = Set<String>(), out: [Hit] = []
        for h in hits {
            guard seen.insert(h.groupKey).inserted else { continue }
            out.append(h)
            if out.count >= limit { break }
        }
        return out
    }

    private struct Row { var hit: Hit; var norm: String; var titleNorm: String }

    private func fetch(ids: [Int64], filter: Filter) -> [Row] {
        var out: [Row] = []
        for part in stride(from: 0, to: ids.count, by: 500).map({ Array(ids[$0..<min($0 + 500, ids.count)]) }) {
            var clauses = ["c.id IN (" + part.map(String.init).joined(separator: ",") + ")"]
            var params: [SQLiteDB.Value] = []
            Self.addFilter(filter, to: &clauses, &params)
            let sql = "SELECT c.id, c.kind, c.owner, c.sub, c.page, c.line, c.title, c.heading, c.body, c.norm, c.title_norm FROM chunk c WHERE "
                + clauses.joined(separator: " AND ")
            out += ((try? db.query(sql, params)) ?? []).map(Self.row)
        }
        return out
    }

    private static func addFilter(_ filter: Filter, to clauses: inout [String], _ params: inout [SQLiteDB.Value]) {
        if !filter.kinds.isEmpty {
            clauses.append("c.kind IN (" + SQLiteDB.placeholders(filter.kinds.count) + ")")
            params += filter.kinds.sorted().map { .text($0) }
        }
        if !filter.owners.isEmpty {
            // 限定文档：PDF 页与批注的 owner 是文档 id；习题的 owner 是题 id，所属文档记在 sub（`doc:<id>`）。笔记 / 上下文不属于文档，筛掉
            let marks = SQLiteDB.placeholders(filter.owners.count)
            clauses.append("(c.owner IN (\(marks)) OR c.sub IN (\(marks)))")
            params += filter.owners.sorted().map { .text($0) } + filter.owners.sorted().map { .text("doc:" + $0) }
        }
        if let p = filter.notePrefix, !p.isEmpty {
            clauses.append("(c.kind <> 'markdown' OR substr(c.owner, 1, ?) = ?)")
            params += [.int(Int64(p.count)), .text(p)]
        }
    }

    private static func row(_ r: [String: Any]) -> Row {
        let sub = r["sub"] as? String ?? ""
        let kind = r["kind"] as? String ?? ""
        return Row(hit: Hit(chunkID: r["id"] as? Int64 ?? 0, kind: kind, owner: r["owner"] as? String ?? "",
                            sub: sub, page: (r["page"] as? Int64).map(Int.init), line: (r["line"] as? Int64).map(Int.init),
                            title: r["title"] as? String ?? "", heading: r["heading"] as? String ?? "",
                            body: r["body"] as? String ?? "", score: 0,
                            docID: kind == "exercise" && sub.hasPrefix("doc:") ? String(sub.dropFirst(4)) : nil),
                   norm: r["norm"] as? String ?? "", titleNorm: r["title_norm"] as? String ?? "")
    }

    private func candidates(terms: [String], all: Bool, filter: Filter, cap: Int) -> [Row] {
        var clauses: [String] = [], params: [SQLiteDB.Value] = []
        let long = terms.filter { $0.count >= 3 }, short = terms.filter { $0.count < 3 }
        func ftsQuote(_ t: String) -> String { "\"" + t.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        func likeEscape(_ t: String) -> String {
            t.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
        }
        var termClauses: [String] = []
        if !long.isEmpty {
            termClauses.append("c.id IN (SELECT rowid FROM chunk_fts WHERE chunk_fts MATCH ?)")
            params.append(.text(long.map(ftsQuote).joined(separator: all ? " AND " : " OR ")))
        }
        for t in short {
            termClauses.append("(c.norm LIKE ? ESCAPE '\\' OR c.title_norm LIKE ? ESCAPE '\\')")
            params += [.text("%\(likeEscape(t))%"), .text("%\(likeEscape(t))%")]
        }
        clauses.append("(" + termClauses.joined(separator: all ? " AND " : " OR ") + ")")
        Self.addFilter(filter, to: &clauses, &params)
        let sql = "SELECT c.id, c.kind, c.owner, c.sub, c.page, c.line, c.title, c.heading, c.body, c.norm, c.title_norm FROM chunk c WHERE "
            + clauses.joined(separator: " AND ") + " LIMIT \(cap)"
        return ((try? db.query(sql, params)) ?? []).map(Self.row)
    }
}

extension Notification.Name {
    /// 搜索索引里笔记 / 批注的链接变了（`userInfo["workspace"]` = 索引身份，`SearchSources.indexID`）。「关联」面板据此重取。
    public static let searchIndexLinksChanged = Notification.Name("UniReader.searchIndexLinksChanged")
}

