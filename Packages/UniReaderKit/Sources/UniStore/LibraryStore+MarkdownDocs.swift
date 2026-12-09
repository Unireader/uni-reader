import Foundation

// Markdown 笔记的元数据（md_doc，v15）。正文在 `Notes/` 下的文件里，不进库。
// （清理方案第 63.4 项从 `LibraryStore.swift` 按表拆出；行 → 模型的映射在文件末尾。）

extension LibraryStore {
    // MARK: - Markdown 笔记（v15，`MARKDOWN-NOTES-PLAN.md §2`）

    /// 全部 md 笔记。排序口径与 `allDocuments` 一致（手动排过的 ≥1 在后，没排过的 0 在前、按最近打开）。
    public func allMarkdownDocs() throws -> [LibMarkdownDoc] {
        try db.query("SELECT * FROM md_doc ORDER BY sort_order ASC, last_opened_at DESC", named: LibMarkdownDoc.init(row:))
    }
    public func markdownDoc(id: String) throws -> LibMarkdownDoc? {
        try db.query("SELECT * FROM md_doc WHERE id=?", [.text(id)], named: LibMarkdownDoc.init(row:)).first
    }
    public func markdownDoc(relPath: String) throws -> LibMarkdownDoc? {
        try db.query("SELECT * FROM md_doc WHERE rel_path=?", [.text(relPath)], named: LibMarkdownDoc.init(row:)).first
    }
    /// 插入一行。`id` 由调用方给——导入时要**先分配 id 建好索引、再重写链接**（方案 §4.2），
    /// 所以这里不自己生成。`rel_path` 唯一，撞了就抛（调用方负责先避让，见 `MarkdownImport`）。
    @discardableResult
    public func addMarkdownDoc(id: String, title: String, relPath: String, group: String = "",
                        at date: Date = .now) throws -> LibMarkdownDoc {
        let ts = ISO.string(date)
        try db.run("""
        INSERT INTO md_doc(id,title,rel_path,group_name,sort_order,created_at,updated_at,last_opened_at)
        VALUES(?,?,?,?,0,?,?,?)
        """, [.text(id), .text(title), .text(relPath), .text(group), .text(ts), .text(ts), .text(ts)])
        return LibMarkdownDoc(id: id, title: title, relPath: relPath, group: group,
                              createdAt: date, updatedAt: date, lastOpenedAt: date)
    }
    /// 正文存盘后打时间戳（离线镜像按它取新）。
    public func touchMarkdownDoc(id: String, at date: Date = .now) throws {
        try db.run("UPDATE md_doc SET updated_at=? WHERE id=?", [.text(ISO.string(date)), .text(id)])
    }
    public func updateMarkdownLastOpened(id: String, at date: Date = .now) throws {
        try db.run("UPDATE md_doc SET last_opened_at=? WHERE id=?", [.text(ISO.string(date)), .text(id)])
    }
    /// 删行。**不删文件**——文件的去留由 `WorkspaceManager` 决定（同 `deleteLocation` 的分工）。
    public func deleteMarkdownDoc(id: String) throws {
        try db.run("DELETE FROM md_doc WHERE id=?", [.text(id)])
    }
}

extension LibMarkdownDoc {
    init(row r: SQLiteDB.NamedRow) throws {
        self.init(id: try r.text("id"), title: try r.text("title"), relPath: try r.text("rel_path"),
                  group: try r.text("group_name"), sortOrder: try r.int("sort_order"),
                  createdAt: try r.date("created_at"), updatedAt: try r.date("updated_at"),
                  lastOpenedAt: try r.date("last_opened_at"))
    }
}
