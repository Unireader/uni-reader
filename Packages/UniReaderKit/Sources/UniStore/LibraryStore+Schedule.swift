import Foundation

// 日程（schedule_plan / schedule_item，v26；`SCHEDULE-PLAN.md`）。
// （清理方案第 63.4 项从 `LibraryStore.swift` 按表拆出；行 → 模型的映射在文件末尾。）

extension LibraryStore {
    // MARK: - 日程（schedule_plan / schedule_item，v26；`SCHEDULE-PLAN.md`）

    /// 全部计划，最近建的在前。
    public func schedulePlans() throws -> [LibSchedulePlan] {
        try db.query("SELECT * FROM schedule_plan ORDER BY created_at DESC, id", named: LibSchedulePlan.init(row:))
    }
    public func schedulePlan(id: String) throws -> LibSchedulePlan? {
        try db.query("SELECT * FROM schedule_plan WHERE id=?", [.text(id)], named: LibSchedulePlan.init(row:)).first
    }
    /// 新建或整行覆盖（同 id）。`updated_at` 由调用方给。
    public func upsertSchedulePlan(_ p: LibSchedulePlan) throws {
        try db.run("""
        INSERT INTO schedule_plan(id, title, goal, agent, created_at, updated_at) VALUES(?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET title=excluded.title, goal=excluded.goal, agent=excluded.agent,
          updated_at=excluded.updated_at
        """, [.text(p.id), .text(p.title), .text(p.goal), .text(p.agent),
              .text(ISO.string(p.createdAt)), .text(ISO.string(p.updatedAt))])
    }

    /// 每份计划的事项数与做完的数（计划 id → (共, 做完)；不属于哪份计划的记在空串下）。
    public func schedulePlanCounts() throws -> [String: (total: Int, done: Int)] {
        var out: [String: (total: Int, done: Int)] = [:]
        for r in try db.query("""
        SELECT plan_id, COUNT(*) AS n, SUM(CASE WHEN done_at <> '' THEN 1 ELSE 0 END) AS d
        FROM schedule_item GROUP BY plan_id
        """) {
            out[r["plan_id"] as? String ?? ""] = (Int(r["n"] as? Int64 ?? 0), Int(r["d"] as? Int64 ?? 0))
        }
        return out
    }

    public func scheduleItem(id: String) throws -> LibScheduleItem? {
        try db.query("SELECT * FROM schedule_item WHERE id=?", [.text(id)], named: LibScheduleItem.init(row:)).first
    }

    /// 事项排序：日子 → 不定时的在前、定了时间的按开始时间 → 同一天里的先后 → 建的先后。
    private static let scheduleOrder = "ORDER BY day, start_min, seq, created_at, id"

    /// 排在 `from`…`to`（含两头，`YYYY-MM-DD`）之间的事项；`planId` 非 nil = 只要这份计划的。
    public func scheduleItems(from: String, to: String, planId: String? = nil) throws -> [LibScheduleItem] {
        var sql = "SELECT * FROM schedule_item WHERE day <> '' AND day >= ? AND day <= ?"
        var params: [SQLiteDB.Value] = [.text(from), .text(to)]
        if let planId { sql += " AND plan_id=?"; params.append(.text(planId)) }
        return try db.query(sql + " " + Self.scheduleOrder, params, named: LibScheduleItem.init(row:))
    }
    /// 一份计划的全部事项（没排日期的排最后）。
    public func scheduleItems(planId: String) throws -> [LibScheduleItem] {
        try db.query("SELECT * FROM schedule_item WHERE plan_id=? ORDER BY day = '', day, start_min, seq, created_at, id",
                     [.text(planId)], named: LibScheduleItem.init(row:))
    }
    /// id 以 `prefix` 开头的事项（MCP 认 8 位前缀用；不分大小写）。
    public func scheduleItems(idPrefix prefix: String) throws -> [LibScheduleItem] {
        try db.query("SELECT * FROM schedule_item WHERE upper(id) LIKE upper(?) || '%' ESCAPE '\\' LIMIT 5",
                     [.text(prefix.replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_"))], named: LibScheduleItem.init(row:))
    }
    /// 还没排日期的事项。
    public func undatedScheduleItems() throws -> [LibScheduleItem] {
        try db.query("SELECT * FROM schedule_item WHERE day = '' ORDER BY seq, created_at, id", named: LibScheduleItem.init(row:))
    }
    /// 过期没做完的：排在 `day` 之前（不含）、还没打勾的。
    public func overdueScheduleItems(before day: String) throws -> [LibScheduleItem] {
        try db.query("SELECT * FROM schedule_item WHERE day <> '' AND day < ? AND done_at = '' " + Self.scheduleOrder,
                     [.text(day)], named: LibScheduleItem.init(row:))
    }
    /// 某一天里下一件不定时事项的 `seq`（排在最后）。
    public func nextScheduleSeq(day: String) throws -> Int {
        let r = try db.query("SELECT MAX(seq) AS m FROM schedule_item WHERE day=?", [.text(day)]).first
        return Int(r?["m"] as? Int64 ?? 0) + 1
    }

    /// 新建或整行覆盖（同 id），一批在一个事务里写。`updated_at` 由调用方给。
    public func upsertScheduleItems(_ items: [LibScheduleItem]) throws {
        guard !items.isEmpty else { return }
        try db.transaction {
            for m in items {
                try db.run("""
                INSERT INTO schedule_item(id, plan_id, title, detail, day, start_min, duration_min, done_at, result, seq,
                  agent, created_at, updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
                ON CONFLICT(id) DO UPDATE SET plan_id=excluded.plan_id, title=excluded.title, detail=excluded.detail,
                  day=excluded.day, start_min=excluded.start_min, duration_min=excluded.duration_min,
                  done_at=excluded.done_at, result=excluded.result, seq=excluded.seq, agent=excluded.agent,
                  updated_at=excluded.updated_at
                """, [.text(m.id), .text(m.planId), .text(m.title), .text(m.detail), .text(m.day),
                      .int(Int64(m.startMin)), .int(Int64(m.durationMin)), .text(m.doneAt.map(ISO.string) ?? ""),
                      .text(m.result), .int(Int64(m.seq)), .text(m.agent),
                      .text(ISO.string(m.createdAt)), .text(ISO.string(m.updatedAt))])
            }
        }
    }

    /// 删几份计划（连同名下的事项）和几件事项。归档进回收站由上层先做（红线⑪）。
    public func deleteSchedule(planIds: [String], itemIds: [String]) throws {
        try db.transaction {
            if !planIds.isEmpty {
                let marks = SQLiteDB.placeholders(planIds.count)
                let p = planIds.map { SQLiteDB.Value.text($0) }
                try db.run("DELETE FROM schedule_item WHERE plan_id IN (\(marks))", p)
                try db.run("DELETE FROM schedule_plan WHERE id IN (\(marks))", p)
            }
            if !itemIds.isEmpty {
                let marks = SQLiteDB.placeholders(itemIds.count)
                try db.run("DELETE FROM schedule_item WHERE id IN (\(marks))", itemIds.map { .text($0) })
            }
        }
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
