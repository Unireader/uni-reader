import Foundation

// 按 PDF 内容哈希记的三样：页面几何缓存（page_geom，Mac 私有）、扫描页对齐（page_align，v14）、OCR 结果（ocr_page，v3）。
// （清理方案第 63.4 项从 `LibraryStore.swift` 按表拆出；行 → 模型的映射在文件末尾。）

extension LibraryStore {
    // MARK: - 页面几何缓存（page_geom）

    /// 某内容的每页高度（文档单位）；没缓存或页数对不上 → nil（上层按 PDF 现算并回填）。
    public func pageHeights(contentHash: String, pageCount: Int) throws -> [Double]? {
        let rows = try db.query("SELECT page_count, heights FROM page_geom WHERE content_hash=?",
                                [.text(contentHash)]) { r in (Int(r.int64(0)), r.blob(1)) }
        guard let row = rows.first, row.0 == pageCount,
              let hs = try? JSONDecoder().decode([Double].self, from: row.1), hs.count == pageCount else { return nil }
        return hs
    }
    public func savePageHeights(contentHash: String, heights: [Double]) throws {
        let data = try JSONEncoder().encode(heights)
        try db.run("""
        INSERT INTO page_geom(content_hash,page_count,heights,created_at) VALUES(?,?,?,?)
        ON CONFLICT(content_hash) DO UPDATE SET page_count=excluded.page_count, heights=excluded.heights, created_at=excluded.created_at
        """, [.text(contentHash), .int(Int64(heights.count)), .blob(data), .text(ISO.string(.now))])
    }

    // MARK: - 扫描页对齐（page_align，v14，`SCAN-ALIGN-PLAN.md §3`）

    /// 某内容的对齐参数行（没测过 → nil）。开关开没开都返回，调用方看 `enabled`。
    public func pageAlign(contentHash: String) throws -> PageAlignRow? {
        try db.query("SELECT * FROM page_align WHERE content_hash=?", [.text(contentHash)], named: PageAlignRow.init(row:)).first
    }
    /// 全部开着的对齐参数行（参考窗索引一次取齐，别逐篇查）。
    public func enabledPageAligns() throws -> [PageAlignRow] {
        try db.query("SELECT * FROM page_align WHERE enabled=1", named: PageAlignRow.init(row:))
    }
    /// 写一整行（测量完 / 离线镜像合并按 `updated_at` 取新时用）。
    public func upsertPageAlign(_ r: PageAlignRow) throws {
        try db.run("""
        INSERT INTO page_align(content_hash,enabled,page_count,payload,created_at,updated_at) VALUES(?,?,?,?,?,?)
        ON CONFLICT(content_hash) DO UPDATE SET enabled=excluded.enabled, page_count=excluded.page_count,
          payload=excluded.payload, created_at=excluded.created_at, updated_at=excluded.updated_at
        """, [.text(r.contentHash), .int(r.enabled ? 1 : 0), .int(Int64(r.pageCount)), .blob(r.payload),
              .text(ISO.string(r.createdAt)), .text(ISO.string(r.updatedAt))])
    }
    /// 只切开关（参数不动、不重测）。
    public func setPageAlignEnabled(contentHash: String, on: Bool, at date: Date = .now) throws {
        try db.run("UPDATE page_align SET enabled=?, updated_at=? WHERE content_hash=?",
                   [.int(on ? 1 : 0), .text(ISO.string(date)), .text(contentHash)])
    }
    /// 离线镜像合并：把这一行**原样**（时间戳字符串逐字，不经 Date 往返）写到另一个库，覆盖对面同键那一行。
    /// 逐字搬是为了下一轮干跑两侧 `updated_at` 相等、不再判出差异。没有这一行 → false。
    @discardableResult
    func copyPageAlign(contentHash: String, to other: LibraryStore) throws -> Bool {
        guard let r = try db.query("SELECT * FROM page_align WHERE content_hash=?", [.text(contentHash)]).first
        else { return false }
        try other.db.run("""
        INSERT INTO page_align(content_hash,enabled,page_count,payload,created_at,updated_at) VALUES(?,?,?,?,?,?)
        ON CONFLICT(content_hash) DO UPDATE SET enabled=excluded.enabled, page_count=excluded.page_count,
          payload=excluded.payload, created_at=excluded.created_at, updated_at=excluded.updated_at
        """, [.text(contentHash), .int(r["enabled"] as? Int64 ?? 0), .int(r["page_count"] as? Int64 ?? 0),
              .blob(r["payload"] as? Data ?? Data()), .text(r["created_at"] as? String ?? ""),
              .text(r["updated_at"] as? String ?? "")])
        return true
    }

    // MARK: - OCR 缓存（ocr_page，v3）

    /// 取某内容(hash) 某页某引擎的 OCR 缓存（miss → nil，上层再真跑 OCR 并回填）。
    public func ocrPage(contentHash: String, page: Int, provider: String) throws -> OCRPage? {
        try db.query("SELECT * FROM ocr_page WHERE content_hash=? AND page=? AND provider=?",
                     [.text(contentHash), .int(Int64(page)), .text(provider)], named: OCRPage.init(row:)).first
    }
    /// 回填/更新一页的 OCR 结果。
    public func upsertOCRPage(_ p: OCRPage) throws {
        try db.run("""
        INSERT INTO ocr_page(content_hash,page,provider,payload,lang,created_at) VALUES(?,?,?,?,?,?)
        ON CONFLICT(content_hash,page,provider) DO UPDATE SET
          payload=excluded.payload, lang=excluded.lang, created_at=excluded.created_at
        """, [.text(p.contentHash), .int(Int64(p.page)), .text(p.provider),
              .blob(p.payload), p.lang.map { .text($0) } ?? .null, .text(ISO.string(p.createdAt))])
    }
    /// **只补不覆盖**地写一页（`INSERT OR IGNORE`）：目标库已经有这个键就一个字都不动。
    ///
    /// 离线镜像合并专用（方案 §4）。与 `upsertOCRPage` 的差别正是那里要的语义：合并只负责把
    /// 对面缺的页补上，不替用户判断「同一页的两份识别结果哪份更好」——同内容同引擎，本就等价。
    func insertOCRPageIfAbsent(_ p: OCRPage) throws {
        try db.run("""
        INSERT OR IGNORE INTO ocr_page(content_hash,page,provider,payload,lang,created_at)
        VALUES(?,?,?,?,?,?)
        """, [.text(p.contentHash), .int(Int64(p.page)), .text(p.provider),
              .blob(p.payload), p.lang.map { .text($0) } ?? .null, .text(ISO.string(p.createdAt))])
    }
    /// 清除某内容(hash)的全部 OCR 缓存（hash 变化/重关联时用）。
    public func deleteOCRPages(contentHash: String) throws {
        try db.run("DELETE FROM ocr_page WHERE content_hash=?", [.text(contentHash)])
    }
    /// 某内容(hash) 某引擎已缓存的**全部**页 payload（页 → JSON）。
    /// 用途：一次性建水印指纹（`OCRWatermark.Profile`）——它要的是**跨页**统计，
    /// 而阅读区是逐页懒加载的，攒不出样本；库里往往整本都跑完了，一次读出来即可。
    public func allOCRPayloads(contentHash: String, provider: String) throws -> [Int: Data] {
        let rows = try db.query("SELECT page,payload FROM ocr_page WHERE content_hash=? AND provider=?",
                                [.text(contentHash), .text(provider)])
        var out: [Int: Data] = [:]
        for r in rows {
            guard let page = r["page"] as? Int64, let payload = r["payload"] as? Data else { continue }
            out[Int(page)] = payload
        }
        return out
    }

    /// 某内容(hash) 某引擎已缓存的 OCR 页数（>0 → 打开文档时自动启用 OCR 文本层，缓存直接复用）。
    public func ocrPageCount(contentHash: String, provider: String) throws -> Int {
        let rows = try db.query("SELECT COUNT(*) AS c FROM ocr_page WHERE content_hash=? AND provider=?",
                                [.text(contentHash), .text(provider)])
        return Int((rows.first?["c"] as? Int64) ?? 0)
    }
    /// 某内容(hash) 某引擎 OCR 缓存的「版本戳」：页数 + 最近一次写入时间。新识别一页、重识别（`upsertOCRPage` 会刷新
    /// `created_at`）、删掉（扫描页对齐开关 / 重关联）都会让它变。给整本读进内存的那份缓存核对还新不新鲜（App 的 `DocReader`）。
    public func ocrStamp(contentHash: String, provider: String) throws -> String {
        let rows = try db.query("SELECT COUNT(*) AS c, MAX(created_at) AS t FROM ocr_page WHERE content_hash=? AND provider=?",
                                [.text(contentHash), .text(provider)])
        let c = (rows.first?["c"] as? Int64) ?? 0
        let t = (rows.first?["t"] as? String) ?? ""
        return "\(c)|\(t)"
    }
}

extension PageAlignRow {
    init(row r: SQLiteDB.NamedRow) throws {
        self.init(contentHash: try r.text("content_hash"), enabled: try r.bool("enabled"),
                  pageCount: try r.int("page_count"), payload: try r.blob("payload"),
                  createdAt: try r.date("created_at"), updatedAt: try r.date("updated_at"))
    }
}

extension OCRPage {
    init(row r: SQLiteDB.NamedRow) throws {
        self.init(contentHash: try r.text("content_hash"), page: try r.int("page"), provider: try r.text("provider"),
                  payload: try r.blob("payload"), lang: try r.optionalText("lang"), createdAt: try r.date("created_at"))
    }
}
