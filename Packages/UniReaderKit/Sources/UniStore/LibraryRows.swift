import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// 行 → 模型（清理方案第 63.3 项）：每个模型一个 `init(row:)`，按列名读（`SQLiteDB.NamedRow`）。
// 原来是 `LibraryStore` 末尾 200 行 `r["x"] as? String ?? ""`：列名写错、类型变了都静默成默认值，时间认不出就当成「现在」。
// 现在 SELECT 里没有的列直接抛错（测试一跑就知道），NOT NULL 的列不再写默认值，可空的列明写 `optional…`。
// 列的含义见 `LibrarySchema` 的建表语句；第 63.4 项会把这些跟着各自的表拆到各表的文件里。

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

extension LibMarkdownDoc {
    init(row r: SQLiteDB.NamedRow) throws {
        self.init(id: try r.text("id"), title: try r.text("title"), relPath: try r.text("rel_path"),
                  group: try r.text("group_name"), sortOrder: try r.int("sort_order"),
                  createdAt: try r.date("created_at"), updatedAt: try r.date("updated_at"),
                  lastOpenedAt: try r.date("last_opened_at"))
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

extension LibExercise {
    init(row r: SQLiteDB.NamedRow) throws {
        self.init(id: try r.text("id"), documentId: try r.optionalText("document_id"), page: try r.optionalInt("page"),
                  seq: try r.int("seq"), kind: try r.int("kind"),
                  number: try r.text("number"), section: try r.text("section"), payload: try r.blob("payload"),
                  starred: try r.bool("starred"), wrong: try r.bool("wrong"), source: try r.text("source"),
                  createdAt: try r.date("created_at"), updatedAt: try r.date("updated_at"),
                  chapter: LibraryStore.chapterPath(try r.text("chapter")),
                  note: try r.text("note"),
                  tags: LibraryStore.chapterPath(try r.text("tags")),
                  marks: try r.text("marks"))
    }
}

extension LibExerciseAttempt {
    init(row r: SQLiteDB.NamedRow) throws {
        self.init(id: try r.text("id"), exerciseId: try r.text("exercise_id"), answer: try r.text("answer"),
                  correct: try r.optionalBool("correct"), elapsedMs: try r.int("elapsed_ms"),
                  createdAt: try r.date("created_at"), source: try r.text("source"),
                  ink: try r.nonEmptyBlob("ink"), judgedBy: try r.text("judged_by"), feedback: try r.text("feedback"))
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

extension LibImage {
    init(row r: SQLiteDB.NamedRow) throws {
        self.init(sha256: try r.text("sha256"), ext: try r.text("ext"),
                  width: try r.int("width"), height: try r.int("height"), bytes: try r.int("bytes"),
                  createdAt: try r.date("created_at"), orphanedAt: try r.optionalDate("orphaned_at"))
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

extension LibAgentContext {
    init(row r: SQLiteDB.NamedRow) throws {
        self.init(id: try r.text("id"), title: try r.text("title"), summary: try r.text("summary"),
                  agent: try r.text("agent"), sessionId: try r.text("session_id"),
                  createdAt: try r.date("created_at"), updatedAt: try r.date("updated_at"))
    }
}

extension LibAgentMemory {
    init(row r: SQLiteDB.NamedRow) throws {
        self.init(id: try r.text("id"), content: try r.text("content"), agent: try r.text("agent"),
                  createdAt: try r.date("created_at"), updatedAt: try r.date("updated_at"))
    }
}

extension LibAgentTurn {
    init(row r: SQLiteDB.NamedRow) throws {
        self.init(id: try r.text("id"), conversationId: try r.text("conversation_id"), agent: try r.text("agent"),
                  sessionId: try r.text("session_id"), userText: try r.text("user_text"), replyText: try r.text("reply_text"),
                  createdAt: try r.date("created_at"), updatedAt: try r.date("updated_at"))
    }
}

extension LibSchedulePlan {
    init(row r: SQLiteDB.NamedRow) throws {
        self.init(id: try r.text("id"), title: try r.text("title"), goal: try r.text("goal"), agent: try r.text("agent"),
                  createdAt: try r.date("created_at"), updatedAt: try r.date("updated_at"))
    }
}

extension LibScheduleItem {
    init(row r: SQLiteDB.NamedRow) throws {
        // done_at 是 NOT NULL 的文本列，空串 = 没做完
        self.init(id: try r.text("id"), planId: try r.text("plan_id"), title: try r.text("title"),
                  detail: try r.text("detail"), day: try r.text("day"),
                  startMin: try r.int("start_min"), durationMin: try r.int("duration_min"),
                  doneAt: try r.optionalDate("done_at"), result: try r.text("result"),
                  seq: try r.int("seq"), agent: try r.text("agent"),
                  createdAt: try r.date("created_at"), updatedAt: try r.date("updated_at"))
    }
}
