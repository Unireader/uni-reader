import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// 画板笔记（board_note / board_item / board_page，v16 / v17）。题目的草稿纸也是画板（`group_name = exercise`）。
// （清理方案第 63.4 项从 `LibraryStore.swift` 按表拆出；行 → 模型的映射在文件末尾。）

extension LibraryStore {
    // MARK: - 画板笔记（board_note / board_item，v16；`BOARD-NOTE-PLAN.md §2`）

    /// 题目草稿纸（`EXERCISE-PLAN.md §29`）：一道题一张，存成画板（`board_note.id` = 题目 id），
    /// `group_name` 记这个值——不是画板笔记，列表 / 统计里都不算。
    public static let exerciseScratchGroup = "exercise"

    /// 画板笔记列表（不含题目草稿纸）。按新建时间排、新的在前：打开 / 编辑都不挪位置（用户 2026-11-20 定，所有端一致）。
    public func boards() throws -> [LibBoard] {
        try db.query("SELECT * FROM board_note WHERE group_name <> ? ORDER BY created_at DESC, id",
                     [.text(Self.exerciseScratchGroup)], named: LibBoard.init(row:))
    }
    public func board(id: String) throws -> LibBoard? {
        try db.query("SELECT * FROM board_note WHERE id=?", [.text(id)], named: LibBoard.init(row:)).first
    }
    public func upsertBoard(_ b: LibBoard) throws {
        try db.run("""
        INSERT INTO board_note(id,title,bg,pattern,group_name,created_at,updated_at,viewport_x,viewport_y,viewport_zoom,last_opened_at)
        VALUES(?,?,?,?,?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET title=excluded.title, bg=excluded.bg, pattern=excluded.pattern,
          group_name=excluded.group_name, updated_at=excluded.updated_at, last_opened_at=excluded.last_opened_at
        """, [.text(b.id), .text(b.title), .text(b.bg), .text(b.pattern), .text(b.groupName),
              .text(ISO.string(b.createdAt)), .text(ISO.string(b.updatedAt)),
              .double(b.viewportX), .double(b.viewportY), .double(b.viewportZoom),
              b.lastOpenedAt.map { .text(ISO.string($0)) } ?? .null])
    }
    /// 只记「最近打开」（不动 `updated_at`——打开不算改动，否则离线镜像会把没改过的画板当成改过）。
    public func touchBoardOpened(id: String, at: Date = .now) throws {
        try db.run("UPDATE board_note SET last_opened_at=? WHERE id=?", [.text(ISO.string(at)), .text(id)])
    }
    /// 只记视口（离开时的原点 + 缩放，`BOARD-NOTE-PLAN.md`「记住上次滚动位置」）：同上，不动 `updated_at`，
    /// 单纯挪动视口不算内容修改，否则离线镜像/协作会把只是看了看的画板判成「改过」。
    public func saveBoardViewport(id: String, x: Double, y: Double, zoom: Double) throws {
        try db.run("UPDATE board_note SET viewport_x=?, viewport_y=?, viewport_zoom=? WHERE id=?",
                   [.double(x), .double(y), .double(zoom), .text(id)])
    }
    /// 删一篇画板笔记，连同上面的全部条目（外键 CASCADE）。归档进回收站由上层先做。
    public func deleteBoard(id: String) throws {
        try db.run("DELETE FROM board_note WHERE id=?", [.text(id)])
    }
    public func boardItems(boardId: String) throws -> [LibBoardItem] {
        try db.query("SELECT * FROM board_item WHERE board_id=? ORDER BY created_at ASC",
                     [.text(boardId)], named: LibBoardItem.init(row:))
    }
    public func boardItemCounts() throws -> [String: Int] {
        let rows = try db.query("SELECT board_id, COUNT(*) FROM board_item GROUP BY board_id") { r in
            (r.text(0), Int(r.int64(1)))
        }
        return Dictionary(rows, uniquingKeysWith: +)
    }
    public func upsertBoardItem(_ i: LibBoardItem) throws {
        let up = ISO.string(i.updatedAt)
        try db.run("""
        INSERT INTO board_item(id,board_id,kind,x,y,w,h,payload,created_at,updated_at,points,points_at)
        VALUES(?,?,?,?,?,?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET kind=excluded.kind, x=excluded.x, y=excluded.y, w=excluded.w, h=excluded.h,
          payload=excluded.payload, updated_at=excluded.updated_at, points=excluded.points, points_at=excluded.points_at
        """, [.text(i.id), .text(i.boardId), .int(Int64(i.kind)),
              .double(i.rect.origin.x), .double(i.rect.origin.y), .double(i.rect.width), .double(i.rect.height),
              .blob(inkPayloadForWrite(i.payload, points: i.points)), .text(ISO.string(i.createdAt)), .text(up),
              i.points.map { .blob($0) } ?? .null, i.points == nil ? .null : .text(up)])
    }
    public func deleteBoardItem(id: String) throws { try db.run("DELETE FROM board_item WHERE id=?", [.text(id)]) }

    /// 一批画板条目的增删一个事务写（同 `writeNotesBatch`，返回没写成的 id → 原因）。
    public func writeBoardItemsBatch(upserts: [LibBoardItem], deleteIds: [String]) throws -> [String: Error] {
        try batch(upserts: upserts, deleteIds: deleteIds, upsert: upsertBoardItem, delete: { try deleteBoardItem(id: $0) })
    }

    // 分页画板的页（board_page，v17；`BOARD-NOTE-PLAN.md §9`）
    public func boardPages(boardId: String) throws -> [LibBoardPage] {
        try db.query("SELECT * FROM board_page WHERE board_id=? ORDER BY sort_key ASC, created_at ASC",
                     [.text(boardId)], named: LibBoardPage.init(row:))
    }
    public func upsertBoardPage(_ p: LibBoardPage) throws {
        try db.run("""
        INSERT INTO board_page(id,board_id,sort_key,width,height,template,created_at,updated_at)
        VALUES(?,?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET sort_key=excluded.sort_key, width=excluded.width, height=excluded.height,
          template=excluded.template, updated_at=excluded.updated_at
        """, [.text(p.id), .text(p.boardId), .double(p.sortKey), .double(p.width), .double(p.height),
              .text(p.template), .text(ISO.string(p.createdAt)), .text(ISO.string(p.updatedAt))])
    }
    public func deleteBoardPage(id: String) throws { try db.run("DELETE FROM board_page WHERE id=?", [.text(id)]) }
}

extension LibBoard {
    init(row r: SQLiteDB.NamedRow) throws {
        self.init(id: try r.text("id"), title: try r.text("title"), bg: try r.text("bg"), pattern: try r.text("pattern"),
                  groupName: try r.text("group_name"),
                  createdAt: try r.date("created_at"), updatedAt: try r.date("updated_at"),
                  viewportX: try r.double("viewport_x"), viewportY: try r.double("viewport_y"),
                  viewportZoom: try r.double("viewport_zoom"),
                  lastOpenedAt: try r.optionalDate("last_opened_at"))
    }
}

extension LibBoardItem {
    init(row r: SQLiteDB.NamedRow) throws {
        self.init(id: try r.text("id"), boardId: try r.text("board_id"), kind: try r.int("kind"),
                  rect: CGRect(x: try r.double("x"), y: try r.double("y"), width: try r.double("w"), height: try r.double("h")),
                  payload: try r.blob("payload"),
                  createdAt: try r.date("created_at"), updatedAt: try r.date("updated_at"),
                  points: try r.nonEmptyBlob("points"), pointsValid: try LibNote.pointsValid(r))
    }
}

extension LibBoardPage {
    init(row r: SQLiteDB.NamedRow) throws {
        self.init(id: try r.text("id"), boardId: try r.text("board_id"), sortKey: try r.double("sort_key"),
                  width: try r.double("width"), height: try r.double("height"), template: try r.text("template"),
                  createdAt: try r.date("created_at"), updatedAt: try r.date("updated_at"))
    }
}
