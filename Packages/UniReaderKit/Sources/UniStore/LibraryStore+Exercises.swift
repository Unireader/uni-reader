import Foundation

// 习题（exercise / exercise_attempt，v20；`EXERCISE-PLAN.md §2`）。
// （清理方案第 63.4 项从 `LibraryStore.swift` 按表拆出；行 → 模型的映射在文件末尾。）

extension LibraryStore {
    // MARK: - 习题（exercise / exercise_attempt，v20；`EXERCISE-PLAN.md §2`）

    /// 习题，按「文档 → 页 → 页内先后」排（练习顺序）。`documentId` nil = 整个工作区。
    public func exercises(documentId: String? = nil) throws -> [LibExercise] {
        if let documentId {
            return try db.query("SELECT * FROM exercise WHERE document_id=? ORDER BY page, seq, created_at",
                                [.text(documentId)], named: LibExercise.init(row:))
        }
        return try db.query("SELECT * FROM exercise ORDER BY document_id, page, seq, created_at", named: LibExercise.init(row:))
    }
    public func exercise(id: String) throws -> LibExercise? {
        try db.query("SELECT * FROM exercise WHERE id=?", [.text(id)], named: LibExercise.init(row:)).first
    }

    /// id 以 `prefix` 开头的题（不分大小写），最多 `limit` 道：短链接 `&ex=<前 8 位>` 认题用（2026-12-12），
    /// 取 2 道就知道是不是唯一。
    public func exercises(idPrefix prefix: String, limit: Int = 2) throws -> [LibExercise] {
        try db.query("SELECT * FROM exercise WHERE UPPER(id) LIKE ? LIMIT ?",
                     [.text(prefix.uppercased() + "%"), .int(Int64(limit))], named: LibExercise.init(row:))
    }
    /// 同一篇文档同一页的习题（导入去重时拿来比，`EXERCISE-PLAN.md §2.1`）。`page` nil = 不知道页的那些。
    public func exercises(documentId: String, page: Int?) throws -> [LibExercise] {
        if let page {
            return try db.query("SELECT * FROM exercise WHERE document_id=? AND page=?",
                                [.text(documentId), .int(Int64(page))], named: LibExercise.init(row:))
        }
        return try db.query("SELECT * FROM exercise WHERE document_id=? AND page IS NULL",
                            [.text(documentId)], named: LibExercise.init(row:))
    }
    /// 不关联 PDF 的题（`document_id` 为空，`EXERCISE-PLAN.md §33`），按页内先后排。
    public func looseExercises() throws -> [LibExercise] {
        try db.query("SELECT * FROM exercise WHERE document_id IS NULL ORDER BY seq, created_at", named: LibExercise.init(row:))
    }
    /// 不关联 PDF 的题在侧栏的数里记在这个「文档 id」底下（= App 层 `ExerciseScope.looseId`，§33）。
    public static let looseExerciseOwner = "-"
    /// 写一道题的**内容**。已存在（同 id）时只覆盖内容列，`starred` / `wrong` / `note` / `marks` / `created_at` 一个不动——
    /// 那是用户状态，Agent 重导题目不能把收藏、错题本和笔记冲掉（笔记另走 `setExerciseNote`）。
    /// 章节也在这里写（它是题的归属，不是用户状态；要不要沿用旧值由上层定，见 `WorkspaceManager.importExercises`）。
    public func upsertExercise(_ e: LibExercise) throws {
        try db.run("""
        INSERT INTO exercise(id,document_id,page,seq,kind,number,section,payload,starred,wrong,source,created_at,updated_at,chapter,note,tags,marks)
        VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET document_id=excluded.document_id, page=excluded.page, seq=excluded.seq,
          kind=excluded.kind, number=excluded.number, section=excluded.section, payload=excluded.payload,
          source=excluded.source, updated_at=excluded.updated_at, chapter=excluded.chapter, tags=excluded.tags
        """, [.text(e.id), e.documentId.map { .text($0) } ?? .null, e.page.map { .int(Int64($0)) } ?? .null,
              .int(Int64(e.seq)), .int(Int64(e.kind)), .text(e.number), .text(e.section), .blob(e.payload),
              .int(e.starred ? 1 : 0), .int(e.wrong ? 1 : 0), .text(e.source),
              .text(ISO.string(e.createdAt)), .text(ISO.string(e.updatedAt)), .text(Self.chapterText(e.chapter)),
              .text(e.note), .text(Self.chapterText(e.tags)), .text(e.marks)])
    }

    /// 章节路径 ↔ 库里那一列（JSON 字符串数组；空路径存空串，便于 `chapter=''` 直接筛）。
    public static func chapterText(_ path: [String]) -> String {
        guard !path.isEmpty, let d = try? JSONSerialization.data(withJSONObject: path, options: [.withoutEscapingSlashes]),
              let s = String(data: d, encoding: .utf8) else { return "" }
        return s
    }
    public static func chapterPath(_ text: String) -> [String] {
        guard !text.isEmpty, let d = text.data(using: .utf8),
              let a = try? JSONSerialization.jsonObject(with: d) as? [String] else { return [] }
        return a
    }

    /// 改几道题的章节（列表右键「设置章节…」）。
    public func setExerciseChapter(ids: [String], _ path: [String], at: Date = .now) throws {
        try db.transaction {
            for id in ids {
                try db.run("UPDATE exercise SET chapter=?, updated_at=? WHERE id=?",
                           [.text(Self.chapterText(path)), .text(ISO.string(at)), .text(id)])
            }
        }
    }

    /// 不关联 PDF 的题记在 `looseExerciseOwner` 底下（§33）。
    /// 每篇文档每个章节几道题、最早在第几页、几道在错题本里、几道收藏了（侧栏的章节树用：数 + 排序；一条 GROUP BY，不读 payload）。
    /// 没页码的题不参与「最早」（全没页码 → `Int.max`）。
    public func exerciseChapterCounts() throws -> [(documentId: String, chapter: [String], count: Int, firstPage: Int, wrong: Int,
                                             starred: Int)] {
        try db.query("""
        SELECT COALESCE(document_id, '\(Self.looseExerciseOwner)'), chapter, COUNT(*), MIN(page), SUM(wrong), SUM(starred)
        FROM exercise GROUP BY document_id, chapter
        """, row: { r in (r.text(0), Self.chapterPath(r.text(1)), Int(r.int64(2)), r.isNull(3) ? Int.max : Int(r.int64(3)),
                          Int(r.int64(4)), Int(r.int64(5))) })
    }
    /// 每篇文档每个章节**做过**的题数，以及其中收藏了的几道（侧栏习题行尾「已做 / 共」用，`EXERCISE-PLAN.md §16`）。
    /// 「做过」= 至少一次作答（含书上的作答），同「只看没做过」的标准。一条 GROUP BY，不读 payload。
    public func exerciseDoneCounts() throws -> [(documentId: String, chapter: [String], done: Int, starred: Int)] {
        try db.query("""
        SELECT COALESCE(document_id, '\(Self.looseExerciseOwner)'), chapter, COUNT(*), SUM(starred) FROM exercise e
        WHERE EXISTS (SELECT 1 FROM exercise_attempt a WHERE a.exercise_id = e.id)
        GROUP BY document_id, chapter
        """, row: { r in (r.text(0), Self.chapterPath(r.text(1)), Int(r.int64(2)), Int(r.int64(3))) })
    }
    /// 一批题一个事务（MCP `import_exercises` 一次几十道，中途出错整批不落）。
    public func upsertExercises(_ rows: [LibExercise]) throws {
        try db.transaction { for e in rows { try upsertExercise(e) } }
    }
    /// 侧栏要的几个数：总数 / 错题本 / 收藏 / 每篇文档几道（一条 GROUP BY；不关联 PDF 的题记在 `looseExerciseOwner` 底下）。
    public func exerciseCounts() throws -> (total: Int, wrong: Int, starred: Int, byDocument: [String: Int]) {
        var total = 0, wrong = 0, starred = 0
        var byDoc: [String: Int] = [:]
        for (doc, n, w, s) in try db.query("""
        SELECT COALESCE(document_id, '\(Self.looseExerciseOwner)'), COUNT(*), SUM(wrong), SUM(starred)
        FROM exercise GROUP BY document_id
        """, row: { r in (r.text(0), Int(r.int64(1)), Int(r.int64(2)), Int(r.int64(3))) }) {
            total += n; wrong += w; starred += s
            byDoc[doc] = n
        }
        return (total, wrong, starred, byDoc)
    }
    public func setExerciseStarred(id: String, _ on: Bool, at: Date = .now) throws {
        try db.run("UPDATE exercise SET starred=?, updated_at=? WHERE id=?",
                   [.int(on ? 1 : 0), .text(ISO.string(at)), .text(id)])
    }
    public func setExerciseWrong(id: String, _ on: Bool, at: Date = .now) throws {
        try db.run("UPDATE exercise SET wrong=?, updated_at=? WHERE id=?",
                   [.int(on ? 1 : 0), .text(ISO.string(at)), .text(id)])
    }
    /// 题目标签（v24）：整组替换。改 `updated_at`，离线镜像按它取新。
    public func setExerciseTags(id: String, _ tags: [String], at: Date = .now) throws {
        try db.run("UPDATE exercise SET tags=?, updated_at=? WHERE id=?",
                   [.text(Self.chapterText(tags)), .text(ISO.string(at)), .text(id)])
    }
    /// 一批题的标签一个事务。
    public func setExercisesTags(_ list: [(id: String, tags: [String])], at: Date = .now) throws {
        try db.transaction { for c in list { try setExerciseTags(id: c.id, c.tags, at: at) } }
    }
    /// 题目上的高亮（v27，`EXERCISE-PLAN.md §32`）：JSON 数组，空串 = 没有。改 `updated_at`，离线镜像按它取新。
    public func setExerciseMarks(id: String, _ marks: String, at: Date = .now) throws {
        try db.run("UPDATE exercise SET marks=?, updated_at=? WHERE id=?",
                   [.text(marks), .text(ISO.string(at)), .text(id)])
    }
    /// 题目笔记（v22，`EXERCISE-PLAN.md §12`）：空串 = 删掉笔记。改 `updated_at`，离线镜像按它取新。
    public func setExerciseNote(id: String, _ note: String, at: Date = .now) throws {
        try db.run("UPDATE exercise SET note=?, updated_at=? WHERE id=?",
                   [.text(note), .text(ISO.string(at)), .text(id)])
    }
    /// 删几道题（作答记录随外键级联删掉）。归档进回收站由上层先做。
    public func deleteExercises(ids: [String]) throws {
        guard !ids.isEmpty else { return }
        let marks = SQLiteDB.placeholders(ids.count)
        try db.run("DELETE FROM exercise WHERE id IN (\(marks))", ids.map { .text($0) })
    }

    /// 记一次作答；答错（`correct == false`）时同一个事务里把题放进错题本（`EXERCISE-PLAN.md` 拍板 ③：
    /// 答错进、只能手动出，所以答对**不**动 `wrong`）。
    public func recordExerciseAttempt(_ a: LibExerciseAttempt) throws {
        try db.transaction { try insertAttempt(a) }
    }

    /// 一批书上的作答（`source = mark`）一个事务。每道题至多一条：先删这道题旧的那条再写，重导不会越记越多。
    public func recordMarkedAttempts(_ list: [LibExerciseAttempt]) throws {
        try db.transaction { for a in list { try insertAttempt(a) } }
    }

    /// 撤掉一道题书上的作答（`update_exercises` 给 `user_answer: ""`）。错题本不跟着动（只能手动出）。
    public func deleteMarkedAttempt(exerciseId: String) throws {
        try db.run("DELETE FROM exercise_attempt WHERE exercise_id=? AND source=?",
                   [.text(exerciseId), .text(LibExerciseAttempt.markSource)])
    }

    /// 不开事务（调用方包）。书上的作答先删旧的；答错同时进错题本。
    private func insertAttempt(_ a: LibExerciseAttempt) throws {
        if a.source == LibExerciseAttempt.markSource { try deleteMarkedAttempt(exerciseId: a.exerciseId) }
        try db.run("""
        INSERT INTO exercise_attempt(id,exercise_id,answer,correct,elapsed_ms,created_at,source,ink,judged_by,feedback)
        VALUES(?,?,?,?,?,?,?,?,?,?)
        """, [.text(a.id), .text(a.exerciseId), .text(a.answer),
              a.correct.map { .int($0 ? 1 : 0) } ?? .null, .int(Int64(a.elapsedMs)), .text(ISO.string(a.createdAt)),
              .text(a.source), a.ink.map { .blob($0) } ?? .null, .text(a.judgedBy), .text(a.feedback)])
        if a.correct == false { try markWrong(a.exerciseId) }
    }

    /// 放进错题本（已在里面就不动，`updated_at` 也不改）。不开事务。
    private func markWrong(_ exerciseId: String) throws {
        try db.run("UPDATE exercise SET wrong=1, updated_at=? WHERE id=? AND wrong=0",
                   [.text(ISO.string(.now)), .text(exerciseId)])
    }

    /// 判一次作答（自己判 / Agent 判，`EXERCISE-PLAN.md §11.3`）：同一次作答只留一个结论，后判的覆盖前面的。
    /// `feedback` nil = 评语不动（自己判时保留 Agent 原来写的）；判错的同一个事务进错题本（判对不移出，拍板 ③）。
    /// 返回那次作答所属的题；没有这一条 → nil。
    @discardableResult
    public func judgeExerciseAttempt(id: String, correct: Bool, by: String, feedback: String? = nil) throws -> String? {
        var exerciseId: String?
        try db.transaction {
            guard let a = try exerciseAttempt(id: id) else { return }
            exerciseId = a.exerciseId
            if let feedback {
                try db.run("UPDATE exercise_attempt SET correct=?, judged_by=?, feedback=? WHERE id=?",
                           [.int(correct ? 1 : 0), .text(by), .text(feedback), .text(id)])
            } else {
                try db.run("UPDATE exercise_attempt SET correct=?, judged_by=? WHERE id=?",
                           [.int(correct ? 1 : 0), .text(by), .text(id)])
            }
            if !correct { try markWrong(a.exerciseId) }
        }
        return exerciseId
    }

    public func exerciseAttempt(id: String) throws -> LibExerciseAttempt? {
        try db.query("SELECT * FROM exercise_attempt WHERE id=?", [.text(id)], named: LibExerciseAttempt.init(row:)).first
    }

    public func exerciseAttempts(ids: [String]) throws -> [LibExerciseAttempt] {
        guard !ids.isEmpty else { return [] }
        let marks = SQLiteDB.placeholders(ids.count)
        return try db.query("SELECT * FROM exercise_attempt WHERE id IN (\(marks))", ids.map { .text($0) }, named: LibExerciseAttempt.init(row:))
    }

    /// 作答一览（MCP `list_exercise_attempts`）：新的在前。`exerciseIds` / `documentId` 只给一个（都不给 = 整个工作区）；
    /// `ungradedOnly` = 只要填空 / 主观题里还没判的（选择题没答案时也是 NULL，但那种 Agent 判不了，不列）。
    /// `prefix` 非空 = 只要 id 以它开头的（按 8 位前缀认一条）。`wrongOnly` = 只要判了错的；`since` / `until` = 作答时间在这段里
    /// （含 `since`、不含 `until`；2026-12-12 Agent 要「只看错的」与按日期筛）。返回这一页 + 一共几条。
    public func exerciseAttemptPage(exerciseIds: [String]? = nil, documentId: String? = nil, ungradedOnly: Bool = false,
                             wrongOnly: Bool = false, since: Date? = nil, until: Date? = nil,
                             prefix: String? = nil, offset: Int = 0, limit: Int = 50) throws -> (rows: [LibExerciseAttempt], total: Int) {
        var conds: [String] = []
        var args: [SQLiteDB.Value] = []
        if let ids = exerciseIds {
            guard !ids.isEmpty else { return ([], 0) }
            conds.append("a.exercise_id IN (\(SQLiteDB.placeholders(ids.count)))")
            args += ids.map { .text($0) }
        } else if let documentId {
            conds.append("e.document_id=?")
            args.append(.text(documentId))
        }
        if ungradedOnly { conds.append("a.correct IS NULL AND e.kind IN (3,4)") }
        if wrongOnly { conds.append("a.correct = 0") }
        // created_at 存的是 `ISO.string`（同一格式、UTC），按字符串比就是按时间比
        if let since { conds.append("a.created_at >= ?"); args.append(.text(ISO.string(since))) }
        if let until { conds.append("a.created_at < ?"); args.append(.text(ISO.string(until))) }
        if let prefix, !prefix.isEmpty {
            conds.append("UPPER(a.id) LIKE ?")
            args.append(.text(prefix.uppercased() + "%"))
        }
        let whereSQL = conds.isEmpty ? "" : " WHERE " + conds.joined(separator: " AND ")
        let from = " FROM exercise_attempt a JOIN exercise e ON e.id = a.exercise_id" + whereSQL
        let total = try db.query("SELECT COUNT(*)" + from, args) { r in Int(r.int64(0)) }.first ?? 0
        let rows = try db.query("SELECT a.*" + from + " ORDER BY a.created_at DESC LIMIT ? OFFSET ?",
                                args + [.int(Int64(limit)), .int(Int64(offset))], named: LibExerciseAttempt.init(row:))
        return (rows, total)
    }

    /// 答案补上 / 改了之后把这道题的作答**全部重判**（`judge` 拿作答串给出对错，nil = 仍没法判）。
    /// 重判出错的那道题进错题本；重判成对的**不**移出（拍板 ③：只能手动出）。返回改了几条。
    /// 自己判 / Agent 判过的（`judged_by` 非空）**不重判**：那是人或 Agent 对着参考答案下的结论，程序算不出来。
    @discardableResult
    public func rejudgeExerciseAttempts(exerciseId: String, judge: (String) -> Bool?) throws -> Int {
        var changed = 0
        try db.transaction {
            var anyWrong = false
            for a in try exerciseAttempts(exerciseId: exerciseId) where a.judgedBy.isEmpty {
                let c = judge(a.answer)
                if c == false { anyWrong = true }
                guard c != a.correct else { continue }
                try db.run("UPDATE exercise_attempt SET correct=? WHERE id=?",
                           [c.map { .int($0 ? 1 : 0) } ?? .null, .text(a.id)])
                changed += 1
            }
            if anyWrong {
                try db.run("UPDATE exercise SET wrong=1, updated_at=? WHERE id=? AND wrong=0",
                           [.text(ISO.string(.now)), .text(exerciseId)])
            }
        }
        return changed
    }

    public func exerciseAttempts(exerciseId: String) throws -> [LibExerciseAttempt] {
        try db.query("SELECT * FROM exercise_attempt WHERE exercise_id=? ORDER BY created_at",
                     [.text(exerciseId)], named: LibExerciseAttempt.init(row:))
    }

    /// 这几道题的全部作答（老的在前），按题分好（MCP `list_exercises` 给每题第一次 / 最近一次作答用）。没做过的题不在结果里。
    public func exerciseAttempts(exerciseIds ids: [String]) throws -> [String: [LibExerciseAttempt]] {
        var out: [String: [LibExerciseAttempt]] = [:]
        for chunk in SQLiteDB.chunked(ids) {
            for a in try db.query("SELECT * FROM exercise_attempt WHERE exercise_id IN (\(SQLiteDB.placeholders(chunk.count))) ORDER BY created_at",
                                  chunk.map { .text($0) }, named: LibExerciseAttempt.init(row:)) {
                out[a.exerciseId, default: []].append(a)
            }
        }
        return out
    }
    /// 每道做过的题的作答统计（一条 GROUP BY + 一条取最近一次 + 一条取书上的作答）。没做过的题不在结果里。
    public func exerciseAttemptStats() throws -> [String: ExerciseAttemptStats] {
        try exerciseAttemptStats(only: nil)
    }

    /// 只算这几道题的（交卷 / 判题后重读那一道，清理方案 64.4：原来交卷后在内存里手工累加，与这里的 SQL 是同一套规则的两份）。
    public func exerciseAttemptStats(ids: [String]) throws -> [String: ExerciseAttemptStats] {
        var out: [String: ExerciseAttemptStats] = [:]
        for chunk in SQLiteDB.chunked(ids) {
            try out.merge(exerciseAttemptStats(only: chunk), uniquingKeysWith: { a, _ in a })
        }
        return out
    }

    /// [only] nil = 全部题；否则只算这几道（一批不超过 `SQLiteDB.chunked` 的上限）。
    private func exerciseAttemptStats(only ids: [String]?) throws -> [String: ExerciseAttemptStats] {
        var out: [String: ExerciseAttemptStats] = [:]
        // 每条查询都加同一个「只算这几道」条件（ids 为 nil 时为空）
        let inIds = ids.map { "exercise_id IN (\(SQLiteDB.placeholders($0.count)))" }
        let idArgs: [SQLiteDB.Value] = ids?.map { .text($0) } ?? []
        let whereIds = inIds.map { " WHERE \($0)" } ?? ""
        let andIds = inIds.map { " AND \($0)" } ?? ""
        for (id, n, ok, bad, open) in try db.query("""
        SELECT exercise_id, COUNT(*), SUM(correct=1), SUM(correct=0), SUM(correct IS NULL) FROM exercise_attempt\(whereIds) GROUP BY exercise_id
        """, idArgs, row: { r in (r.text(0), Int(r.int64(1)), Int(r.int64(2)), Int(r.int64(3)), Int(r.int64(4))) }) {
            out[id] = ExerciseAttemptStats(attempts: n, correct: ok, wrong: bad, ungraded: open)
        }
        for (id, ans, c, aid, by) in try db.query(
            "SELECT exercise_id, answer, correct, id, judged_by FROM exercise_attempt WHERE source=?\(andIds)",
            [.text(LibExerciseAttempt.markSource)] + idArgs,
            row: { r -> (String, String, Int64?, String, String) in
                (r.text(0), r.text(1), r.isNull(2) ? nil : r.int64(2), r.text(3), r.text(4))
            }) {
            out[id]?.markedAnswer = ans
            out[id]?.markedCorrect = c.map { $0 != 0 }
            out[id]?.markedId = aid
            out[id]?.markedJudgedBy = by
        }
        // 最近一次：同一道题按 created_at 取最大那行（ISO 毫秒串，字典序 = 时间序）
        for (id, last) in try db.query("""
        SELECT a.exercise_id, a.correct FROM exercise_attempt a
        JOIN (SELECT exercise_id, MAX(created_at) AS t FROM exercise_attempt\(whereIds) GROUP BY exercise_id) m
          ON a.exercise_id = m.exercise_id AND a.created_at = m.t
        """, idArgs, row: { r -> (String, Int64?) in (r.text(0), r.isNull(1) ? nil : r.int64(1)) }) {
            out[id]?.lastCorrect = last.map { $0 != 0 }
        }
        // App 里练的最近一次（书上那条除外）：练习页「上次作答」
        let mark = SQLiteDB.Value.text(LibExerciseAttempt.markSource)
        for (id, ans, at, aid, c, by) in try db.query("""
        SELECT a.exercise_id, a.answer, a.created_at, a.id, a.correct, a.judged_by FROM exercise_attempt a
        JOIN (SELECT exercise_id, MAX(created_at) AS t FROM exercise_attempt WHERE source<>?\(andIds) GROUP BY exercise_id) m
          ON a.exercise_id = m.exercise_id AND a.created_at = m.t AND a.source<>?
        """, [mark] + idArgs + [mark], row: { r -> (String, String, String, String, Int64?, String) in
            (r.text(0), r.text(1), r.text(2), r.text(3), r.isNull(4) ? nil : r.int64(4), r.text(5))
        }) {
            out[id]?.lastAnswer = ans
            out[id]?.lastAt = ISO.date(at)
            out[id]?.lastId = aid
            out[id]?.lastPracticedCorrect = c.map { $0 != 0 }
            out[id]?.lastJudgedBy = by
        }
        return out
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
