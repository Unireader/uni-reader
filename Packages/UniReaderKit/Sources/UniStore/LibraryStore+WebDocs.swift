import Foundation

// 网页课件（web_doc / web_kv，`WEB-DOC-PLAN.md §2`）。
// （清理方案第 63.4 项从 `LibraryStore.swift` 按表拆出；行 → 模型的映射在文件末尾。）

extension LibraryStore {
    // MARK: - 网页（web_doc / web_kv，`WEB-DOC-PLAN.md §2`）

    public func webDocs() throws -> [LibWebDoc] {
        try db.query("SELECT * FROM web_doc ORDER BY COALESCE(last_opened_at, created_at) DESC", named: LibWebDoc.init(row:))
    }
    public func webDoc(id: String) throws -> LibWebDoc? {
        try db.query("SELECT * FROM web_doc WHERE id=?", [.text(id)], named: LibWebDoc.init(row:)).first
    }
    public func upsertWebDoc(_ w: LibWebDoc) throws {
        try db.run("""
        INSERT INTO web_doc(id,title,entry,manifest,bytes,group_name,created_at,updated_at,last_opened_at)
        VALUES(?,?,?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET title=excluded.title, entry=excluded.entry, manifest=excluded.manifest,
          bytes=excluded.bytes, group_name=excluded.group_name, updated_at=excluded.updated_at,
          last_opened_at=excluded.last_opened_at
        """, [.text(w.id), .text(w.title), .text(w.entry), .text(w.manifest), .int(w.bytes), .text(w.groupName),
              .text(ISO.string(w.createdAt)), .text(ISO.string(w.updatedAt)),
              w.lastOpenedAt.map { .text(ISO.string($0)) } ?? .null])
    }
    /// 只记「最近打开」（不动 `updated_at`，同画板：打开不算改动）。
    public func touchWebDocOpened(id: String, at: Date = .now) throws {
        try db.run("UPDATE web_doc SET last_opened_at=? WHERE id=?", [.text(ISO.string(at)), .text(id)])
    }
    /// 删一份网页连同它存的数据（一个事务）。归档进回收站由上层先做。
    public func deleteWebDoc(id: String) throws {
        try db.transaction {
            try db.run("DELETE FROM web_kv WHERE web_id=?", [.text(id)])
            try db.run("DELETE FROM web_doc WHERE id=?", [.text(id)])
        }
    }
    /// 全部网页清单里用到的文件哈希（清理 `Web/`、同步补文件用）。
    public func webFileHashes() throws -> Set<String> { try Self.webFileHashes(db) }
    /// 快照库（上传 / 下载时的 `ServerSyncIO`）也用这一份（清理方案 63.4）。
    public static func webFileHashes(_ db: SQLiteDB) throws -> Set<String> {
        var out = Set<String>()
        for m in try db.query("SELECT manifest FROM web_doc", row: { $0.text(0) }) { out.formUnion(WebAssets.hashes(m)) }
        return out
    }

    static func webKVId(webId: String, key: String) -> String { webId + "\u{1F}" + key }

    public func webKV(webId: String) throws -> [(key: String, value: String)] {
        try db.query("SELECT key, value FROM web_kv WHERE web_id=? ORDER BY key", [.text(webId)],
                     row: { ($0.text(0), $0.text(1)) })
    }
    public func webKVValue(webId: String, key: String) throws -> String? {
        try db.query("SELECT value FROM web_kv WHERE id=?", [.text(Self.webKVId(webId: webId, key: key))],
                     row: { $0.text(0) }).first
    }
    /// 写一个键（值是 JSON 文本）。值没变就不写（不改 `updated_at`，免得同步当成改动）。
    public func setWebKV(webId: String, key: String, value: String, at: Date = .now) throws {
        let id = Self.webKVId(webId: webId, key: key)
        try db.run("""
        INSERT INTO web_kv(id,web_id,key,value,updated_at) VALUES(?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET value=excluded.value, updated_at=excluded.updated_at
        WHERE web_kv.value <> excluded.value
        """, [.text(id), .text(webId), .text(key), .text(value), .text(ISO.string(at))])
    }
    public func removeWebKV(webId: String, key: String) throws {
        try db.run("DELETE FROM web_kv WHERE id=?", [.text(Self.webKVId(webId: webId, key: key))])
    }
    public func clearWebKV(webId: String) throws {
        try db.run("DELETE FROM web_kv WHERE web_id=?", [.text(webId)])
    }
    /// 一份网页存了几个键、共多少字节（上限检查用）。
    public func webKVUsage(webId: String) throws -> (count: Int, bytes: Int) {
        try db.query("SELECT COUNT(*), COALESCE(SUM(LENGTH(CAST(value AS BLOB)) + LENGTH(CAST(key AS BLOB))),0) FROM web_kv WHERE web_id=?",
                     [.text(webId)], row: { (Int($0.int64(0)), Int($0.int64(1))) }).first ?? (0, 0)
    }

    /// 把一份网页（那一行 + 它存的数据）归档。
    public func archiveWebDoc(id: String, to path: String) throws -> TrashStore.Archived {
        try TrashStore.archiveWebDoc(db, webId: id, to: path)
    }
}

extension LibWebDoc {
    init(row r: SQLiteDB.NamedRow) throws {
        self.init(id: try r.text("id"), title: try r.text("title"), entry: try r.text("entry"),
                  manifest: try r.text("manifest"), bytes: try r.int64("bytes"), groupName: try r.text("group_name"),
                  createdAt: try r.date("created_at"), updatedAt: try r.date("updated_at"),
                  lastOpenedAt: try r.optionalDate("last_opened_at"))
    }
}
