import Foundation

// PDF 文档：document / variant / location，导入（按 hash + 路径找到或创建）、关联为同一文档、文件原地改了内容。
// （清理方案第 63.4 项从 `LibraryStore.swift` 按表拆出；行 → 模型的映射在文件末尾。）

extension LibraryStore {
    // MARK: - Document

    public func allDocuments() throws -> [LibDocument] {
        try db.query("SELECT * FROM document ORDER BY sort_order ASC, last_opened_at DESC", named: LibDocument.init(row:))
    }
    public func document(id: String) throws -> LibDocument? {
        try db.query("SELECT * FROM document WHERE id=?", [.text(id)], named: LibDocument.init(row:)).first
    }
    public func updateLastOpened(documentId: String, at date: Date = .now) throws {
        try db.run("UPDATE document SET last_opened_at=? WHERE id=?", [.text(ISO.string(date)), .text(documentId)])
    }
    /// 记录阅读进度（视口顶部所在页 + 页内比例 + 缩放倍率 + 横向滚动比例）。
    /// `hfrac` = offsetX / 页宽：画板模式（v12）下页两侧还有页边，它可以大于 1，
    /// 故上限按 `CanvasMargin.limit` 那一侧的最大可能值放宽（原来硬 clamp 到 1 会把横向位置截断）。
    public func updateProgress(documentId: String, page: Int, frac: Double, zoom: Double, hfrac: Double) throws {
        try db.run("UPDATE document SET read_page=?, read_frac=?, read_zoom=?, read_hfrac=? WHERE id=?",
                   [.int(Int64(page)), .double(min(max(0, frac), 1)), .double(zoom),
                    .double(min(max(0, hfrac), 20)), .text(documentId)])
    }
    /// 画板模式开关（v12，逐文档）。
    public func setCanvasMode(documentId: String, on: Bool) throws {
        try db.run("UPDATE document SET canvas_mode=? WHERE id=?", [.int(on ? 1 : 0), .text(documentId)])
    }
    public func rename(documentId: String, title: String) throws {
        try db.run("UPDATE document SET title=? WHERE id=?", [.text(title), .text(documentId)])
    }
    /// 设置文档分组（v11；空串 = 未分组）。调用方负责 trim。
    public func setGroup(documentId: String, group: String) throws {
        try db.run("UPDATE document SET group_name=? WHERE id=?", [.text(group), .text(documentId)])
    }
    /// 设置文档在侧栏里的手动位次（侧栏拖拽排序，2026-09-03）。
    /// ⚠️ 与 `allDocuments` 的 `ORDER BY sort_order ASC, last_opened_at DESC` 配套：
    /// 手动排过的一律 ≥1，**没排过的仍是 0 → 排在最前**（新加的书还是出现在顶上，与拖拽之前的观感一致）。
    public func setSortOrder(documentId: String, order: Int) throws {
        try db.run("UPDATE document SET sort_order=? WHERE id=?", [.int(Int64(order)), .text(documentId)])
    }
    /// 整组改名（to 为空串 = 解散该组，文档回未分组）。
    public func renameGroup(from: String, to: String) throws {
        try db.run("UPDATE document SET group_name=? WHERE group_name=?", [.text(to), .text(from)])
    }
    public func deleteDocument(id: String) throws {
        try db.run("DELETE FROM document WHERE id=?", [.text(id)])   // variant/location/note 级联删
    }

    // MARK: - Variant / Location

    public func variant(hash: String) throws -> LibVariant? {
        try db.query("SELECT * FROM variant WHERE content_hash=?", [.text(hash)], named: LibVariant.init(row:)).first
    }
    public func variant(id: String) throws -> LibVariant? {
        try db.query("SELECT * FROM variant WHERE id=?", [.text(id)], named: LibVariant.init(row:)).first
    }
    /// 给已有文档添加一个新版本（重定位到内容不同但用户认定为同一文档的文件时用）。
    @discardableResult
    public func addVariant(documentId: String, hash: String, pageCount: Int, path: String, inWorkspace: Bool = false, isRelative: Bool = false) throws -> LibVariant {
        let now = Date.now, varId = UUID().uuidString
        try db.transaction {
            try db.run("INSERT INTO variant(id,document_id,content_hash,page_count,added_at) VALUES(?,?,?,?,?)",
                       [.text(varId), .text(documentId), .text(hash), .int(Int64(pageCount)), .text(ISO.string(now))])
            try Self.insertLocation(db, variantId: varId, path: path, inWorkspace: inWorkspace, isRelative: isRelative, validatedAt: now)
        }
        return LibVariant(id: varId, documentId: documentId, contentHash: hash, pageCount: pageCount, addedAt: now)
    }
    public func variants(documentId: String) throws -> [LibVariant] {
        try db.query("SELECT * FROM variant WHERE document_id=? ORDER BY added_at ASC", [.text(documentId)], named: LibVariant.init(row:))
    }
    public func locations(variantId: String) throws -> [LibLocation] {
        try db.query("SELECT * FROM location WHERE variant_id=? ORDER BY is_valid DESC", [.text(variantId)], named: LibLocation.init(row:))
    }
    /// 逻辑文档的全部路径（跨版本），有效优先。用于打开时探测可用路径。
    public func locations(documentId: String) throws -> [LibLocation] {
        try db.query("""
        SELECT location.* FROM location
        JOIN variant ON location.variant_id = variant.id
        WHERE variant.document_id=? ORDER BY location.is_valid DESC
        """, [.text(documentId)], named: LibLocation.init(row:))
    }
    public func setLocationValidity(id: String, isValid: Bool, at date: Date = .now) throws {
        try db.run("UPDATE location SET is_valid=?, last_validated_at=? WHERE id=?",
                   [.int(isValid ? 1 : 0), .text(ISO.string(date)), .text(id)])
    }
    /// 逻辑文档下所有「已复制进工作区」的 location（path 为工作区相对路径）。
    public func inWorkspaceLocations(documentId: String) throws -> [LibLocation] {
        try db.query("""
        SELECT location.* FROM location JOIN variant ON location.variant_id = variant.id
        WHERE variant.document_id=? AND location.in_workspace=1
        """, [.text(documentId)], named: LibLocation.init(row:))
    }
    @discardableResult
    public func addLocation(variantId: String, path: String, inWorkspace: Bool, isRelative: Bool = false) throws -> LibLocation {
        try Self.insertLocation(db, variantId: variantId, path: path, inWorkspace: inWorkspace, isRelative: isRelative, validatedAt: .now)
    }

    /// 往 `location` 表插一行（有效）。对**一条连接**写：工作区自己的库走上面的方法，快照库（离线副本 `MirrorBuilder`、
    /// 导出 `ServerExport`、上传 `ServerSyncIO`）也用这一份（清理方案 63.4，原来七处各写一遍 SQL）。
    /// `validatedAt` nil = 还没核对过（上传前的快照库：文件在服务器上，本机没核对）。
    @discardableResult
    public static func insertLocation(_ db: SQLiteDB, variantId: String, path: String, inWorkspace: Bool, isRelative: Bool,
                                      validatedAt: Date?) throws -> LibLocation {
        let id = UUID().uuidString
        try db.run("INSERT INTO location(id,variant_id,path,is_valid,last_validated_at,in_workspace,is_relative) VALUES(?,?,?,1,?,?,?)",
                   [.text(id), .text(variantId), .text(path), validatedAt.map { .text(ISO.string($0)) } ?? .null,
                    .int(inWorkspace ? 1 : 0), .int(isRelative ? 1 : 0)])
        return LibLocation(id: id, variantId: variantId, path: path, isValid: true, lastValidatedAt: validatedAt,
                           inWorkspace: inWorkspace, isRelative: isRelative)
    }
    public func removeLocation(id: String) throws { try db.run("DELETE FROM location WHERE id=?", [.text(id)]) }

    /// 有没有哪条 location 记着这个路径（不分版本）。下载时挑落盘路径用：`PDFs/<哈希>.pdf` 可能已被别的版本占着
    /// （原地改过内容、关联为新版本之后，新版本的文件仍叫旧哈希的名字），照名字下下去会把新内容盖掉。
    public func locationExists(path: String) throws -> Bool {
        try db.query("SELECT 1 FROM location WHERE path=? LIMIT 1", [.text(path)]).first != nil
    }

    // MARK: - 文件原地改了内容（「关联为新版本」，2026-11-02）

    /// 按内容哈希记的三样（OCR 结果 / 扫描页对齐 / 页高）照抄一份到新哈希下，新哈希已有的不覆盖。
    /// 只在**页数没变**时由调用方调：原地加目录 / 改元数据这类改动页面本身没动，这三样照旧有效；
    /// 不抄的话新版本要重新识别（云端 OCR 再收一次费）、重新测对齐（开着对齐的书，批注会对不上页面）。
    public func copyContentCaches(from oldHash: String, to newHash: String) throws {
        guard !oldHash.isEmpty, !newHash.isEmpty, oldHash != newHash else { return }
        let p: [SQLiteDB.Value] = [.text(newHash), .text(oldHash)]
        try db.transaction {
            try db.run("""
            INSERT OR IGNORE INTO ocr_page(content_hash,page,provider,payload,lang,created_at)
            SELECT ?, page, provider, payload, lang, created_at FROM ocr_page WHERE content_hash=?
            """, p)
            try db.run("""
            INSERT OR IGNORE INTO page_align(content_hash,enabled,page_count,payload,created_at,updated_at)
            SELECT ?, enabled, page_count, payload, created_at, updated_at FROM page_align WHERE content_hash=?
            """, p)
            try db.run("""
            INSERT OR IGNORE INTO page_geom(content_hash,page_count,heights,created_at)
            SELECT ?, page_count, heights, created_at FROM page_geom WHERE content_hash=?
            """, p)
        }
    }

    /// 被新内容取代的旧版本：本机已经没有任何路径指向它、而且这篇文档还有别的版本时，删掉这一行。
    ///
    /// 为什么要删：不删的话它在服务器上照样是这篇文档的一个版本，而下载 / 网页阅读器都先取**最早**的版本，
    /// 别的设备与网页就一直拿旧文件（2026-11-02 用户报「加了目录没更新」）。删掉后同步把删除带过去，
    /// 别的设备上它连同本机的 location 一起没了，于是去下新版本。
    /// 不经回收站：这一行只有哈希 / 页数 / 时间，对应的文件本机已经被新内容盖掉了，归档也恢复不出东西；
    /// 服务器收到删除照常先归档再删。返回删了没有。
    @discardableResult
    public func deleteVariantIfUnused(id: String) throws -> Bool {
        guard let v = try variant(id: id) else { return false }
        let refs = try db.query("SELECT 1 FROM location WHERE variant_id=? LIMIT 1", [.text(id)])
        guard refs.isEmpty else { return false }
        let siblings = try db.query("SELECT 1 FROM variant WHERE document_id=? AND id<>? LIMIT 1",
                                    [.text(v.documentId), .text(id)])
        guard !siblings.isEmpty else { return false }   // 文档至少留一个版本
        try db.run("DELETE FROM variant WHERE id=?", [.text(id)])
        return true
    }

    /// 补救 2026-11-02 之前「关联为新版本」留下的旧版本（那时只挪路径、不删旧行，旧版本在本机就一条路径都不剩了）。
    /// 认法：旧版本本机没有任何路径；同一篇有一个**更晚加进来**、本机有路径的版本；两者页数相同，
    /// 或新版本的文件正是 `PDFs/<旧版本哈希>.pdf`（从服务器按哈希下下来的那份被原地改了内容）。
    /// ⚠️ 服务器工作区里「别的设备拉过来、本机还没下载」的版本也是一条路径都没有：同一篇在别的设备上「关联为同一文档」
    /// 合并过两版、旧的那版这里没下载时会被认成被取代——所以只在升级后每个工作区跑**一次**（调用方记标记），
    /// 之后的「关联为新版本」当场就删（`WorkspaceManager.rekeyLocation`），不再靠它。
    /// 页数没变的照 `copyContentCaches` 抄一份缓存。返回删了几行。
    @discardableResult
    public func dropSupersededVariants() throws -> Int {
        let rows = try db.query("""
        SELECT v.id AS old_id, v.content_hash AS old_hash, v.page_count AS old_pages,
               w.content_hash AS new_hash, w.page_count AS new_pages
        FROM variant v
        JOIN variant w ON w.document_id = v.document_id AND w.id <> v.id AND w.added_at > v.added_at
        JOIN location l ON l.variant_id = w.id
        WHERE NOT EXISTS (SELECT 1 FROM location x WHERE x.variant_id = v.id)
          AND (w.page_count = v.page_count OR (l.in_workspace = 1 AND l.path = 'PDFs/' || v.content_hash || '.pdf'))
        ORDER BY w.added_at DESC
        """)
        var n = 0
        var done = Set<String>()
        for r in rows {
            guard let id = r["old_id"] as? String, done.insert(id).inserted,
                  let oldHash = r["old_hash"] as? String, let newHash = r["new_hash"] as? String else { continue }
            if let a = r["old_pages"] as? Int64, let b = r["new_pages"] as? Int64, a == b, a > 0 {
                try copyContentCaches(from: oldHash, to: newHash)
            }
            if try deleteVariantIfUnused(id: id) { n += 1 }
        }
        return n
    }

    /// 文档的总页数跟着新版本走（换了内容、页数变了时）。
    public func setPageCount(documentId: String, pageCount: Int) throws {
        try db.run("UPDATE document SET page_count=? WHERE id=? AND page_count<>?",
                   [.int(Int64(pageCount)), .text(documentId), .int(Int64(pageCount))])
    }

    // MARK: - 导入：按 hash + 路径「找到或创建」

    /// 打开一个 PDF 时调用（已算出 hash）。返回其逻辑文档与该版本。
    /// - hash 已知 → 复用其 document/variant，并确保 path 作为 location 存在。
    /// - hash 未知 → 新建 document + variant + location。
    @discardableResult
    public func findOrCreate(hash: String, title: String, pageCount: Int, path: String, isRelative: Bool = false) throws -> (document: LibDocument, variant: LibVariant) {
        if let v = try variant(hash: hash) {
            try ensureLocation(variantId: v.id, path: path, isRelative: isRelative)
            try updateLastOpened(documentId: v.documentId)
            let doc = try document(id: v.documentId) ?? { throw SQLiteError.step("variant 指向的 document 缺失") }()
            return (doc, v)
        }
        let now = Date.now
        let docId = UUID().uuidString, varId = UUID().uuidString
        try db.transaction {
            try db.run("INSERT INTO document(id,title,page_count,added_at,last_opened_at,sort_order) VALUES(?,?,?,?,?,0)",
                       [.text(docId), .text(title), .int(Int64(pageCount)), .text(ISO.string(now)), .text(ISO.string(now))])
            try db.run("INSERT INTO variant(id,document_id,content_hash,page_count,added_at) VALUES(?,?,?,?,?)",
                       [.text(varId), .text(docId), .text(hash), .int(Int64(pageCount)), .text(ISO.string(now))])
            try Self.insertLocation(db, variantId: varId, path: path, inWorkspace: false, isRelative: isRelative, validatedAt: now)
        }
        let doc = LibDocument(id: docId, title: title, pageCount: pageCount, addedAt: now, lastOpenedAt: now, sortOrder: 0)
        let v = LibVariant(id: varId, documentId: docId, contentHash: hash, pageCount: pageCount, addedAt: now)
        return (doc, v)
    }

    /// 确保某 variant 下存在该路径的 location（去重）。
    private func ensureLocation(variantId: String, path: String, isRelative: Bool = false) throws {
        let exists = try db.query("SELECT id FROM location WHERE variant_id=? AND path=?",
                                  [.text(variantId), .text(path)]).first != nil
        if exists {
            try db.run("UPDATE location SET is_valid=1, last_validated_at=? WHERE variant_id=? AND path=?",
                       [.text(ISO.string(.now)), .text(variantId), .text(path)])
        } else {
            try Self.insertLocation(db, variantId: variantId, path: path, inWorkspace: false, isRelative: isRelative, validatedAt: .now)
        }
    }

    /// 「关联为同一文档」：把源 document 的**全部** variant 与 note 并入目标 document，再删源 document。
    /// 用于侧栏「关联到…」把 B 认定为 A 的另一版本。返回是否成功。
    @discardableResult
    public func mergeDocument(sourceId: String, intoTargetId targetId: String) throws -> Bool {
        guard sourceId != targetId,
              try document(id: sourceId) != nil, try document(id: targetId) != nil else { return false }
        try db.transaction {
            try db.run("UPDATE variant SET document_id=? WHERE document_id=?", [.text(targetId), .text(sourceId)])
            try db.run("UPDATE note SET document_id=? WHERE document_id=?", [.text(targetId), .text(sourceId)])
            // 源文档的默认图层行（行 id = 源文档 id，v29）：目标已有默认层就删掉它，否则改成目标的 id
            if try db.query("SELECT 1 FROM ink_layer WHERE id=? COLLATE NOCASE", [.text(targetId)]).isEmpty {
                try db.run("UPDATE ink_layer SET id=? WHERE id=? COLLATE NOCASE", [.text(targetId), .text(sourceId)])
            } else {
                try db.run("DELETE FROM ink_layer WHERE id=? COLLATE NOCASE", [.text(sourceId)])
            }
            try db.run("UPDATE ink_layer SET document_id=? WHERE document_id=?", [.text(targetId), .text(sourceId)])
            try db.run("UPDATE scratch_pad SET document_id=? WHERE document_id=?", [.text(targetId), .text(sourceId)])
            try db.run("UPDATE exercise SET document_id=? WHERE document_id=?", [.text(targetId), .text(sourceId)])
            try db.run("DELETE FROM document WHERE id=?", [.text(sourceId)])
        }
        return true
    }
}

extension LibDocument {
    init(row r: SQLiteDB.NamedRow) throws {
        self.init(id: try r.text("id"), title: try r.text("title"), pageCount: try r.int("page_count"),
                  addedAt: try r.date("added_at"), lastOpenedAt: try r.date("last_opened_at"),
                  sortOrder: try r.int("sort_order"), readPage: try r.int("read_page"),
                  readFrac: try r.double("read_frac"), readZoom: try r.double("read_zoom"),
                  readHFrac: try r.double("read_hfrac"), group: try r.text("group_name"),
                  canvasMode: try r.bool("canvas_mode"))
    }
}

extension LibVariant {
    init(row r: SQLiteDB.NamedRow) throws {
        self.init(id: try r.text("id"), documentId: try r.text("document_id"), contentHash: try r.text("content_hash"),
                  pageCount: try r.int("page_count"), addedAt: try r.date("added_at"))
    }
}

extension LibLocation {
    init(row r: SQLiteDB.NamedRow) throws {
        self.init(id: try r.text("id"), variantId: try r.text("variant_id"), path: try r.text("path"),
                  isValid: try r.bool("is_valid"), lastValidatedAt: try r.optionalDate("last_validated_at"),
                  inWorkspace: try r.bool("in_workspace"), isRelative: try r.bool("is_relative"))
    }
}
