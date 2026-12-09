import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// note 表：文字笔记 / 高亮 / 书签 / 笔迹 / 图片笔记等（按 `kind` 分），笔迹按页窗口的窄查询、批量写。
// （清理方案第 63.4 项从 `LibraryStore.swift` 按表拆出；行 → 模型的映射在文件末尾。）

extension LibraryStore {
    // MARK: - Note

    /// 整个工作区的笔记条数（笔迹一笔也算一条）。借出记录里存一份纯展示用，
    /// 让用户在源盘那端一眼看出「借走时是 3800 条」。
    public func noteCount() -> Int {
        let r = (try? db.query("SELECT COUNT(*) AS n FROM note")) ?? []
        return Int((r.first?["n"] as? Int64) ?? 0)
    }

    public func notes(documentId: String) throws -> [LibNote] {
        try db.query("SELECT * FROM note WHERE document_id=? ORDER BY page ASC, created_at ASC", [.text(documentId)], named: noteRow)
    }
    /// 只取某一类。**开文档必须用它**：`note` 表混着五类（文字注解 0 / AI 会话 1 / 页内笔迹 2 /
    /// 高亮 3 / 草稿纸笔迹 4），而 `load()` 里五个 loader 各要一类——都用上面那个不带 kind 的版本，
    /// 就是把整张表连同全部 payload **读五遍**再在 Swift 里筛。
    /// 2026-09-02 实测（3506 行 / 13.9MB 的文档）：五次全表读 1090ms，换成五次窄查约 220ms。
    public func notes(documentId: String, kind: Int) throws -> [LibNote] {
        try db.query("SELECT * FROM note WHERE document_id=? AND kind=? ORDER BY page ASC, created_at ASC",
                     [.text(documentId), .int(Int64(kind))], named: noteRow)
    }
    /// 整个工作区的某一类（回顾点 kind=8 要跨文档列）。
    public func notes(kind: Int) throws -> [LibNote] {
        try db.query("SELECT * FROM note WHERE kind=? ORDER BY document_id ASC, page ASC, created_at ASC",
                     [.int(Int64(kind))], named: noteRow)
    }
    /// 一个事务里删掉 [deleteIds]、写入 [upserts]（自建目录整份替换用：中途失败就全不改）。
    public func replaceNotes(deleteIds: [String], upserts: [LibNote]) throws {
        try db.transaction {
            for id in deleteIds { try deleteNote(id: id) }
            for n in upserts { try upsertNote(n) }
        }
    }
    /// 一批笔记的增删一个事务写（一次落盘）。单条失败不连累别的，返回没写成的 id → 原因（调用方留着下次再写，清理方案 P0-3）；
    /// 事务开不了 / 提交不了就抛出（这一批都没写成）。
    public func writeNotesBatch(upserts: [LibNote], deleteIds: [String]) throws -> [String: Error] {
        try batch(upserts: upserts, deleteIds: deleteIds, upsert: upsertNote, delete: { try deleteNote(id: $0) })
    }

    /// 一个事务里逐条写，记下写不成的那几条。
    func batch<Row: Identifiable>(upserts: [Row], deleteIds: [String], upsert: (Row) throws -> Void,
                                          delete: (String) throws -> Void) throws -> [String: Error] where Row.ID == String {
        var failed: [String: Error] = [:]
        try db.transaction {
            for r in upserts { do { try upsert(r) } catch { failed[r.id] = error } }
            for id in deleteIds { do { try delete(id) } catch { failed[id] = error } }
        }
        return failed
    }

    public func notes(documentId: String, page: Int) throws -> [LibNote] {
        try db.query("SELECT * FROM note WHERE document_id=? AND page=? ORDER BY created_at ASC",
                     [.text(documentId), .int(Int64(page))], named: noteRow)
    }
    /// 笔迹专用窄查询（kind=2 页内 / kind=4 草稿纸）：只取四列、按位置读、不走 `[String: Any]`。
    /// 排序与 `notes(documentId:kind:)` 一致（页 → 落库时间 = 绘制叠放序）。
    /// 开文档最热的一条读（`DocTabModel.loadInk`），在后台线程调；一条语句一把锁，与主线程互不干扰。
    public func inkRows(documentId: String, kind: Int) throws -> [LibInkRow] {
        try db.query("SELECT id, kind, page, payload, points, points_at IS updated_at FROM note WHERE document_id=? AND kind=? ORDER BY page ASC, created_at ASC",
                     [.text(documentId), .int(Int64(kind))]) { r in
            let row = Self.inkRow(r)
            self.remember(row.id)
            return row
        }
    }

    /// 读一行 note 并记下非规范 id（见 `storedID`）。
    private func noteRow(_ r: SQLiteDB.NamedRow) throws -> LibNote {
        let n = try LibNote(row: r)
        remember(n.id)
        return n
    }

    /// `SELECT id, kind, page, payload, points, points_at IS updated_at` 的一行（v18：第 5 列二进制点集，
    /// 第 6 列「二进制是否最新」——`IS` 让两边都是 NULL 时也为真，但那时 points 为空、不会被用）。
    private static func inkRow(_ r: SQLiteDB.Row) -> LibInkRow {
        let pts = r.blob(4)
        return LibInkRow(id: r.text(0), kind: Int(r.int64(1)), page: Int(r.int64(2)), payload: r.blob(3),
                         points: pts.isEmpty ? nil : pts, pointsValid: r.int64(5) != 0)
    }

    // MARK: 页内笔迹按页窗口装载（`INK-PAGING-PLAN.md §4`）——下面这几条都不读 payload 里的点

    /// 某页区间的页内笔迹行（kind=2），排序同上。走 `idx_note_document_page`；`kind` 在几十行里过滤。
    public func inkRows(documentId: String, kind: Int, pages: ClosedRange<Int>) throws -> [LibInkRow] {
        try db.query("""
        SELECT id, kind, page, payload, points, points_at IS updated_at FROM note
        WHERE document_id=? AND kind=? AND page BETWEEN ? AND ? ORDER BY page ASC, created_at ASC
        """, [.text(documentId), .int(Int64(kind)), .int(Int64(pages.lowerBound)), .int(Int64(pages.upperBound))]) { r in
            let row = Self.inkRow(r)
            self.remember(row.id)
            return row
        }
    }

    /// 全篇按页汇总（笔数 / 最小 y / 出现过的笔色），给检查器的按页列表。一条 GROUP BY；
    /// `json_extract` 要解每行 payload 的 JSON（几千行几十毫秒），调用方放后台。
    public func inkPageSummaries(documentId: String) throws -> [LibInkPageSummary] {
        try db.query("""
        SELECT page, COUNT(*), MIN(anchor_y), json_group_array(DISTINCT json_extract(payload, '$.color'))
        FROM note WHERE document_id=? AND kind=? GROUP BY page ORDER BY page ASC
        """, [.text(documentId), .int(Int64(2))]) { r in
            LibInkPageSummary(page: Int(r.int64(0)), count: Int(r.int64(1)), minY: r.double(2), colorsJSON: r.text(3))
        }
    }

    /// 各图层的笔数（图层面板的「删除会连带 N 笔」）。键是 payload 里的 `layerId`，统一成**大写**
    /// （Swift 写的本来就是大写 UUID，别的端写小写也归到一起）；老数据没这个键 → 空串，调用方按默认图层算。
    public func inkLayerCounts(documentId: String) throws -> [String: Int] {
        let rows = try db.query("""
        SELECT UPPER(COALESCE(json_extract(payload, '$.layerId'), '')), COUNT(*)
        FROM note WHERE document_id=? AND kind=? GROUP BY 1
        """, [.text(documentId), .int(Int64(2))]) { r in (r.text(0), Int(r.int64(1))) }
        return Dictionary(rows, uniquingKeysWith: +)
    }

    /// 删整层的笔迹（窗口外那些内存里没有、对账删不到的行）。`layerId` 传 UUID 字符串（大小写不论）；
    /// 传默认图层 id 时把没有 `layerId` 键的老行一并算进去。返回删掉的行数。
    @discardableResult
    public func deleteInkStrokes(documentId: String, layerId: String, isDefaultLayer: Bool) throws -> Int {
        let cond = isDefaultLayer
            ? "(json_extract(payload, '$.layerId') = ? COLLATE NOCASE OR json_extract(payload, '$.layerId') IS NULL)"
            : "json_extract(payload, '$.layerId') = ? COLLATE NOCASE"
        let before = try inkCount(documentId: documentId)
        try db.run("DELETE FROM note WHERE document_id=? AND kind=? AND \(cond)",
                   [.text(documentId), .int(Int64(2)), .text(layerId)])
        return before - (try inkCount(documentId: documentId))
    }

    /// 页内笔迹总数。
    public func inkCount(documentId: String) throws -> Int {
        let r = try db.query("SELECT COUNT(*) FROM note WHERE document_id=? AND kind=?",
                             [.text(documentId), .int(Int64(2))]) { Int($0.int64(0)) }
        return r.first ?? 0
    }

    /// 挂在**页面坐标**上的批注条数：文字笔记 0 / 页内笔迹 2 / 高亮 3 / 书签 5 / 图片笔记 6 + 草稿纸（锚点在页上）。
    /// 不含 AI 会话（1）与草稿纸上的笔迹（4，画布坐标）。扫描页对齐切换前提示「多少条会偏」用。
    public func pageAnchoredNoteCount(documentId: String) throws -> Int {
        let notes = try db.query("SELECT COUNT(*) FROM note WHERE document_id=? AND kind IN (0,2,3,5,6)",
                                 [.text(documentId)]) { Int($0.int64(0)) }
        let pads = try db.query("SELECT COUNT(*) FROM scratch_pad WHERE document_id=?",
                                [.text(documentId)]) { Int($0.int64(0)) }
        return (notes.first ?? 0) + (pads.first ?? 0)
    }

    /// 按 kind 数一篇文档的 note 行（删除确认框那句「2616 笔笔迹、12 条笔记…」用）。
    /// 一条 GROUP BY，不读 payload。
    public func noteKindCounts(documentId: String) throws -> [Int: Int] {
        let rows = try db.query("SELECT kind, COUNT(*) FROM note WHERE document_id=? GROUP BY kind",
                                [.text(documentId)]) { r in (Int(r.int64(0)), Int(r.int64(1))) }
        return Dictionary(rows, uniquingKeysWith: +)
    }

    /// 全篇页内笔迹的横向范围（归一化，anchor 列 = 包围盒）：画板模式页边宽度的首值
    /// （`CanvasMargin`），不必把整篇点装进内存扫一遍。没有笔迹 → nil。
    public func inkXExtent(documentId: String) throws -> (minX: Double, maxX: Double)? {
        let r = try db.query("""
        SELECT COUNT(*), MIN(anchor_x), MAX(anchor_x + anchor_w) FROM note WHERE document_id=? AND kind=?
        """, [.text(documentId), .int(Int64(2))]) { r in (Int(r.int64(0)), r.double(1), r.double(2)) }
        guard let row = r.first, row.0 > 0 else { return nil }
        return (row.1, row.2)
    }
    public func upsertNote(_ n: LibNote) throws {
        let up = ISO.string(n.updatedAt)
        try db.run("""
        INSERT INTO note(id,document_id,kind,page,anchor_x,anchor_y,anchor_w,anchor_h,payload,created_at,updated_at,points,points_at)
        VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET kind=excluded.kind, page=excluded.page,
          anchor_x=excluded.anchor_x, anchor_y=excluded.anchor_y, anchor_w=excluded.anchor_w, anchor_h=excluded.anchor_h,
          payload=excluded.payload, updated_at=excluded.updated_at, points=excluded.points, points_at=excluded.points_at
        """, [.text(storedID(n.id)), .text(n.documentId), .int(Int64(n.kind)), .int(Int64(n.page)),
              .double(n.anchor.origin.x), .double(n.anchor.origin.y), .double(n.anchor.size.width), .double(n.anchor.size.height),
              .blob(inkPayloadForWrite(n.payload, points: n.points)), .text(ISO.string(n.createdAt)), .text(up),
              n.points.map { .blob($0) } ?? .null, n.points == nil ? .null : .text(up)])
    }

    /// 写库前的笔迹 payload（`BINARY-INK-PLAN.md §4`）：这一行带二进制 → 把 JSON 点摘成 `[]`（点只存二进制）。
    /// 所有写口（页内 / 草稿纸 / 画板）都经这里；上层照旧产出带点的完整 JSON（剪贴板等别处要用）。
    func inkPayloadForWrite(_ payload: Data, points: Data?) -> Data {
        guard points != nil else { return payload }
        return InkPayloadFast.stripPoints(payload)?.rest ?? payload
    }
    public func deleteNote(id: String) throws { try db.run("DELETE FROM note WHERE id=?", [.text(storedID(id))]) }
}

extension LibNote {
    init(row r: SQLiteDB.NamedRow) throws {
        self.init(id: try r.text("id"), documentId: try r.text("document_id"),
                  kind: try r.int("kind"), page: try r.int("page"),
                  anchor: CGRect(x: try r.double("anchor_x"), y: try r.double("anchor_y"),
                                 width: try r.double("anchor_w"), height: try r.double("anchor_h")),
                  payload: try r.blob("payload"),
                  createdAt: try r.date("created_at"), updatedAt: try r.date("updated_at"),
                  points: try r.nonEmptyBlob("points"), pointsValid: try Self.pointsValid(r))
    }

    /// v18 二进制点集是否最新：`points_at` 与 `updated_at` 的**原始字符串**相等（两端时间戳写法不必一致）。
    static func pointsValid(_ r: SQLiteDB.NamedRow) throws -> Bool {
        guard let at = try r.optionalText("points_at") else { return false }
        return at == (try r.text("updated_at"))
    }
}
