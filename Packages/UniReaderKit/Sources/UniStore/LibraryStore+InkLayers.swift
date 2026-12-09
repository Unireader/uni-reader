import Foundation

// 笔迹图层（ink_layer，v7）与 PDF 上的草稿纸（scratch_pad，v8）。
// （清理方案第 63.4 项从 `LibraryStore.swift` 按表拆出；行 → 模型的映射在文件末尾。）

extension LibraryStore {
    // MARK: - 笔迹图层（ink_layer，v7）

    /// 默认图层的 id（模型里的 `InkLayer.defaultID`；老笔迹 payload 没有 `layerId` 键时也归它）。
    static let defaultInkLayerID = "00000000-0000-0000-0000-000000000001"

    /// 🔴 **默认图层在库里的行 id = 所属文档的 id**（v29，2026-11-24，`REQUIREMENTS.md §8`）。
    /// `ink_layer.id` 是全库主键，而默认图层在每篇文档里都叫 `00…01`：v28 及以前只能有一篇占着这一行，
    /// 别的文档「补建默认层」其实是改掉那篇的名字 / 颜色 / 可见性，自己仍然没有图层行，每次打开都再补一次。
    /// 模型与笔迹里照旧用 `00…01`（笔迹一个不改），换算只在这一层：读 = 行 id 等于文档 id → `00…01`，写 / 删反过来。
    /// 安卓 `LibraryStore.inkLayerRowId` 与服务器网页阅读器（`HostedWorkspace+Web`）是同一条规则。
    static func inkLayerRowID(_ layerId: String, documentId: String) -> String {
        layerId.caseInsensitiveCompare(defaultInkLayerID) == .orderedSame ? documentId : layerId
    }
    public static func inkLayerModelID(rowId: String, documentId: String) -> String {
        rowId.caseInsensitiveCompare(documentId) == .orderedSame ? defaultInkLayerID : rowId
    }

    public func inkLayers(documentId: String) throws -> [LibInkLayer] {
        try db.query("SELECT * FROM ink_layer WHERE document_id=? ORDER BY sort_order ASC", [.text(documentId)], named: LibInkLayer.init(row:))
            .map { l in
                remember(l.id)
                var m = l
                m.id = Self.inkLayerModelID(rowId: l.id, documentId: l.documentId)
                return m
            }
    }
    public func upsertInkLayer(_ l: LibInkLayer) throws {
        try db.run("""
        INSERT INTO ink_layer(id,document_id,name,color_key,sort_order,visible,created_at)
        VALUES(?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET name=excluded.name, color_key=excluded.color_key,
          sort_order=excluded.sort_order, visible=excluded.visible
        """, [.text(storedID(Self.inkLayerRowID(l.id, documentId: l.documentId))), .text(l.documentId), .text(l.name),
              .text(l.colorKey), .int(Int64(l.sortOrder)), .int(l.visible ? 1 : 0), .text(ISO.string(l.createdAt))])
    }
    public func deleteInkLayer(id: String, documentId: String) throws {
        try db.run("DELETE FROM ink_layer WHERE id=?", [.text(storedID(Self.inkLayerRowID(id, documentId: documentId)))])
    }

    /// 把 v29 之前的老默认图层行（id 是固定的 `00…01`）改成所属文档的 id。**App 打开工作区时调**（Mac / 安卓各一份），
    /// 改动照常同步出去；服务器不调（它不在本机改用户数据，改了客户端也看不到）。主键所限这样的行至多一条。
    /// 返回改了几行（0 / 1）。
    @discardableResult
    public func normalizeDefaultInkLayers() throws -> Int {
        guard let doc = try db.query("SELECT document_id FROM ink_layer WHERE id=? COLLATE NOCASE",
                                     [.text(Self.defaultInkLayerID)]).first?["document_id"] as? String else { return 0 }
        try db.transaction {
            if try db.query("SELECT 1 FROM ink_layer WHERE id=? COLLATE NOCASE", [.text(doc)]).isEmpty {
                try db.run("UPDATE ink_layer SET id=? WHERE id=? COLLATE NOCASE", [.text(doc), .text(Self.defaultInkLayerID)])
            } else {
                try db.run("DELETE FROM ink_layer WHERE id=? COLLATE NOCASE", [.text(Self.defaultInkLayerID)])
            }
        }
        return 1
    }

    // MARK: - 草稿纸（scratch_pad，v8）

    public func scratchPads(documentId: String) throws -> [LibScratchPad] {
        try db.query("SELECT * FROM scratch_pad WHERE document_id=? ORDER BY created_at ASC",
                     [.text(documentId)], named: LibScratchPad.init(row:))
            .map { p in remember(p.id); return p }
    }
    public func upsertScratchPad(_ p: LibScratchPad) throws {
        try db.run("""
        INSERT INTO scratch_pad(id,document_id,title,anchor_page,anchor_x,anchor_y,bg,pattern,show_page,created_at,updated_at)
        VALUES(?,?,?,?,?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET title=excluded.title, anchor_page=excluded.anchor_page,
          anchor_x=excluded.anchor_x, anchor_y=excluded.anchor_y, bg=excluded.bg,
          pattern=excluded.pattern, show_page=excluded.show_page, updated_at=excluded.updated_at
        """, [.text(storedID(p.id)), .text(p.documentId), .text(p.title), .int(Int64(p.anchorPage)),
              .double(p.anchorX), .double(p.anchorY), .text(p.bg), .text(p.pattern),
              .int(p.showPage ? 1 : 0),
              .text(ISO.string(p.createdAt)), .text(ISO.string(p.updatedAt))])
    }
    /// 删除一张草稿纸。**纸上的笔迹（note kind=4）不在这里删**——它们由上层的 `session.scratchStrokes`
    /// 对账机制按 id 删除（与擦除同一条路径）。这里多删一次只会和对账重复。
    public func deleteScratchPad(id: String) throws {
        try db.run("DELETE FROM scratch_pad WHERE id=?", [.text(storedID(id))])
    }
}

extension LibInkLayer {
    init(row r: SQLiteDB.NamedRow) throws {
        self.init(id: try r.text("id"), documentId: try r.text("document_id"), name: try r.text("name"),
                  colorKey: try r.text("color_key"), sortOrder: try r.int("sort_order"),
                  visible: try r.bool("visible"), createdAt: try r.date("created_at"))
    }
}

extension LibScratchPad {
    init(row r: SQLiteDB.NamedRow) throws {
        self.init(id: try r.text("id"), documentId: try r.text("document_id"), title: try r.text("title"),
                  anchorPage: try r.int("anchor_page"), anchorX: try r.double("anchor_x"), anchorY: try r.double("anchor_y"),
                  bg: try r.text("bg"), pattern: try r.text("pattern"), showPage: try r.bool("show_page"),
                  createdAt: try r.date("created_at"), updatedAt: try r.date("updated_at"))
    }
}
