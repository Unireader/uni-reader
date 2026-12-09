import Foundation

// 图片本体（image，v13；`IMAGE-NOTE-PLAN.md §2~3`）：按内容 SHA-256 存一份，引用数从 note / board_item 现数。
// （清理方案第 63.4 项从 `LibraryStore.swift` 按表拆出；行 → 模型的映射在文件末尾。）

extension LibraryStore {
    // MARK: - 图片本体（image，v13；`IMAGE-NOTE-PLAN.md §2~3`）

    /// 待删除多久后真删（秒）：30 天。
    public static let imagePurgeAfter: TimeInterval = 30 * 86_400

    public func images() throws -> [LibImage] {
        try db.query("SELECT * FROM image ORDER BY created_at ASC", named: LibImage.init(row:))
    }
    public func image(sha256: String) throws -> LibImage? {
        try db.query("SELECT * FROM image WHERE sha256=?", [.text(sha256)], named: LibImage.init(row:)).first
    }
    /// 登记一张图（已存在则不动——同图只有一行，`orphaned_at` 由对账管）。
    public func insertImageIfAbsent(_ im: LibImage) throws {
        try db.run("""
        INSERT OR IGNORE INTO image(sha256,ext,width,height,bytes,created_at,orphaned_at) VALUES(?,?,?,?,?,?,?)
        """, [.text(im.sha256), .text(im.ext), .int(Int64(im.width)), .int(Int64(im.height)),
              .int(Int64(im.bytes)), .text(ISO.string(im.createdAt)),
              im.orphanedAt.map { .text(ISO.string($0)) } ?? .null])
    }
    /// 只删行。**文件由调用方删**（`ImageAssets.remove`）——DAO 不碰文件系统，spike 才能只测库。
    public func deleteImage(sha256: String) throws {
        try db.run("DELETE FROM image WHERE sha256=?", [.text(sha256)])
    }

    /// 每张图当前被引用几次（**数出来的**：`note` kind=6 + `board_item` kind=2 的 payload `image` 键）。
    /// 没被引用的图不在结果里。图片条目几十条顶天，`json_extract` 这点开销可忽略。
    /// 🔴 画板上的图（v16）必须一起数，否则会被当成没人用、30 天后删掉（`BOARD-NOTE-PLAN.md §2.3`）。
    public func imageRefCounts() throws -> [String: Int] {
        var out: [String: Int] = [:]
        for (sha, n) in try db.query("""
        SELECT img, COUNT(*) FROM (
          SELECT json_extract(payload, '$.image') AS img FROM note WHERE kind=?
          UNION ALL
          SELECT json_extract(payload, '$.image') AS img FROM board_item WHERE kind=?
        ) GROUP BY img
        """, [.int(Int64(NoteKind.image)), .int(Int64(BoardItemKind.image))],
             row: { r in (r.text(0), Int(r.int64(1))) }) where !sha.isEmpty {
            out[sha] = n
        }
        return out
    }
    public func imageRefCount(sha256: String) throws -> Int {
        let r = try db.query("""
        SELECT (SELECT COUNT(*) FROM note WHERE kind=? AND json_extract(payload, '$.image')=?)
             + (SELECT COUNT(*) FROM board_item WHERE kind=? AND json_extract(payload, '$.image')=?)
        """, [.int(Int64(NoteKind.image)), .text(sha256),
              .int(Int64(BoardItemKind.image)), .text(sha256)]) { r in Int(r.int64(0)) }
        return r.first ?? 0
    }

    /// 对账 `orphaned_at`（方案 §3 规则 1）：有引用 → 清空；无引用且此前为空 → 记下 `now`。
    /// **已经非空的不重置**——否则「删了又恢复又删」把 30 天越拖越长。返回状态**变了**的 sha 列表。
    /// `only` 非 nil 时只对账那几张（删一条笔记后只需要看它指向的那一张）。
    @discardableResult
    public func reconcileImageOrphans(now: Date = .now, only: Set<String>? = nil) throws -> [String] {
        let refs = try imageRefCounts()
        var changed: [String] = []
        for im in try images() {
            if let only, !only.contains(im.sha256) { continue }
            let referenced = (refs[im.sha256] ?? 0) > 0
            if referenced, im.orphanedAt != nil {
                try db.run("UPDATE image SET orphaned_at=NULL WHERE sha256=?", [.text(im.sha256)])
                changed.append(im.sha256)
            } else if !referenced, im.orphanedAt == nil {
                try db.run("UPDATE image SET orphaned_at=? WHERE sha256=?", [.text(ISO.string(now)), .text(im.sha256)])
                changed.append(im.sha256)
            }
        }
        return changed
    }

    /// 待删除且已到期的图（`orphaned_at < before`）。调用方删文件 + `deleteImage`。
    /// `before` 传「现在」= 立即清理全部待删除；传「现在 − 30 天」= 常规到期清理。
    public func purgeableImages(before: Date) throws -> [LibImage] {
        try db.query("SELECT * FROM image WHERE orphaned_at IS NOT NULL AND orphaned_at < ?",
                     [.text(ISO.string(before))], named: LibImage.init(row:))
    }

    /// 设置页那一行要的数：总数 / 待删除数 / 总字节。
    public func imageStats() -> (total: Int, orphaned: Int, bytes: Int64) {
        let r = (try? db.query("""
        SELECT COUNT(*), SUM(orphaned_at IS NOT NULL), COALESCE(SUM(bytes), 0) FROM image
        """) { r in (Int(r.int64(0)), Int(r.int64(1)), r.int64(2)) }) ?? []
        return r.first ?? (0, 0, 0)
    }
}

extension LibImage {
    init(row r: SQLiteDB.NamedRow) throws {
        self.init(sha256: try r.text("sha256"), ext: try r.text("ext"),
                  width: try r.int("width"), height: try r.int("height"), bytes: try r.int("bytes"),
                  createdAt: try r.date("created_at"), orphanedAt: try r.optionalDate("orphaned_at"))
    }
}
