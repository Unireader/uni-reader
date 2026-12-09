import Foundation

// Agent 上下文 / 记忆 / 对话记录（agent_context v23、agent_memory / agent_turn v25；`ACP-AGENT-PLAN.md`）。
// （清理方案第 63.4 项从 `LibraryStore.swift` 按表拆出；行 → 模型的映射在文件末尾。）

extension LibraryStore {
    // MARK: - Agent 上下文（agent_context，v23；`ACP-AGENT-PLAN.md §12`）

    /// 全部上下文，最近改过的在前。
    public func agentContexts() throws -> [LibAgentContext] {
        try db.query("SELECT * FROM agent_context ORDER BY updated_at DESC, created_at DESC", named: LibAgentContext.init(row:))
    }
    public func agentContext(id: String) throws -> LibAgentContext? {
        try db.query("SELECT * FROM agent_context WHERE id=?", [.text(id)], named: LibAgentContext.init(row:)).first
    }
    /// 新建或整行覆盖（同 id）。`updated_at` 由调用方给（改标题 / 改摘要都要换，离线镜像按它取新）。
    public func upsertAgentContext(_ c: LibAgentContext) throws {
        try db.run("""
        INSERT INTO agent_context(id, title, summary, agent, session_id, created_at, updated_at)
        VALUES(?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET title=excluded.title, summary=excluded.summary, agent=excluded.agent,
          session_id=excluded.session_id, updated_at=excluded.updated_at
        """, [.text(c.id), .text(c.title), .text(c.summary), .text(c.agent), .text(c.sessionId),
              .text(ISO.string(c.createdAt)), .text(ISO.string(c.updatedAt))])
    }
    /// 删几份。归档进回收站由上层先做（红线⑪）。
    public func deleteAgentContexts(ids: [String]) throws {
        guard !ids.isEmpty else { return }
        let marks = SQLiteDB.placeholders(ids.count)
        try db.run("DELETE FROM agent_context WHERE id IN (\(marks))", ids.map { .text($0) })
    }

    // MARK: - Agent 记忆（agent_memory，v25；`ACP-AGENT-PLAN.md §21`）

    /// 全部记忆，最近改过的在前。
    public func agentMemories() throws -> [LibAgentMemory] {
        try db.query("SELECT * FROM agent_memory ORDER BY updated_at DESC, created_at DESC", named: LibAgentMemory.init(row:))
    }
    public func agentMemory(id: String) throws -> LibAgentMemory? {
        try db.query("SELECT * FROM agent_memory WHERE id=?", [.text(id)], named: LibAgentMemory.init(row:)).first
    }
    /// 新建或整行覆盖（同 id）。`updated_at` 由调用方给（离线镜像按它取新）。
    public func upsertAgentMemory(_ m: LibAgentMemory) throws {
        try db.run("""
        INSERT INTO agent_memory(id, content, agent, created_at, updated_at) VALUES(?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET content=excluded.content, agent=excluded.agent, updated_at=excluded.updated_at
        """, [.text(m.id), .text(m.content), .text(m.agent),
              .text(ISO.string(m.createdAt)), .text(ISO.string(m.updatedAt))])
    }
    /// 删几条。归档进回收站由上层先做（红线⑪）。
    public func deleteAgentMemories(ids: [String]) throws {
        guard !ids.isEmpty else { return }
        let marks = SQLiteDB.placeholders(ids.count)
        try db.run("DELETE FROM agent_memory WHERE id IN (\(marks))", ids.map { .text($0) })
    }

    // MARK: - Agent 对话记录（agent_turn，v25；`ACP-AGENT-PLAN.md §22`）

    /// 记一轮（只追加）。
    public func insertAgentTurn(_ t: LibAgentTurn) throws {
        try db.run("""
        INSERT OR IGNORE INTO agent_turn(id, conversation_id, agent, session_id, user_text, reply_text, created_at, updated_at)
        VALUES(?,?,?,?,?,?,?,?)
        """, [.text(t.id), .text(t.conversationId), .text(t.agent), .text(t.sessionId), .text(t.userText),
              .text(t.replyText), .text(ISO.string(t.createdAt)), .text(ISO.string(t.updatedAt))])
    }
    /// 一段对话的各轮，按时间先后。
    public func agentTurns(conversationId: String) throws -> [LibAgentTurn] {
        try db.query("SELECT * FROM agent_turn WHERE conversation_id=? ORDER BY created_at, id",
                     [.text(conversationId)], named: LibAgentTurn.init(row:))
    }
    /// 最近的几段对话：每段的 id、第一句话、轮数、最后一轮的时间，最近的在前。
    public func recentAgentConversations(limit: Int) throws -> [LibAgentConversation] {
        try db.query("""
        SELECT conversation_id, MIN(created_at) AS started, MAX(created_at) AS last, COUNT(*) AS turns,
               (SELECT user_text FROM agent_turn t2 WHERE t2.conversation_id = t1.conversation_id
                ORDER BY created_at, id LIMIT 1) AS first_text,
               (SELECT agent FROM agent_turn t3 WHERE t3.conversation_id = t1.conversation_id
                ORDER BY created_at DESC, id DESC LIMIT 1) AS agent
        FROM agent_turn t1 GROUP BY conversation_id ORDER BY last DESC LIMIT ?
        """, [.int(Int64(limit))]).map { r in
            LibAgentConversation(id: r["conversation_id"] as? String ?? "",
                                 firstUserText: r["first_text"] as? String ?? "",
                                 agent: r["agent"] as? String ?? "",
                                 turns: Int(r["turns"] as? Int64 ?? 0),
                                 startedAt: ISO.date(r["started"] as? String) ?? .now,
                                 lastAt: ISO.date(r["last"] as? String) ?? .now)
        }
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
