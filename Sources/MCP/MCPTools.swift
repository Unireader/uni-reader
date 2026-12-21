import Foundation
import UniCore

/// 工具目录的装配（方案 §7）。每个工具 = 一个 `MCPTool`（说明 / schema / 处理函数），处理函数很薄：
/// 活状态 `await MainActor.run { MCPFacade… }`，读 PDF 走 `DocReader`，然后拼 `MCPToolResult`。
enum MCPTools {
    /// 全部装配（App 启动时调一次）。顺序就是 `tools/list` 的顺序；各组原名「批 1…8」（按做的先后），2026-12-10 按用途改名（MS E17）。
    static func registerAll(into server: MCPServer) {
        registerReading(into: server)
        registerViewing(into: server)
        registerWriting(into: server)
        registerExercises(into: server)
        registerAgentContexts(into: server)
        registerBoardsAndSearch(into: server)
        registerMemories(into: server)
        registerSchedule(into: server)  // 日程（`MCP-PLAN.md §37`，`SCHEDULE-PLAN.md §6`）
        registerWeb(into: server)       // 网页（`WEB-DOC-PLAN.md §7.1`）
        registerImports(into: server)   // 从本机文件 / 目录批量导入（`MCP-PLAN.md §41`）
        registerStats(into: server)     // 统计 `workspace_stats`（`MCP-PLAN.md §38`）
        registerTOCReview(into: server) // 自建目录 `set_toc` + 回顾点（`TOC-REVIEW-PLAN.md §4`）
        // 写进去的公式排不出来就当场提示 Agent 改（`LatexCheck`，用户 2026-11-17）
        server.catalog.afterWrite = { args in
            let texts = MCPCatalog.strings(in: args).filter { $0.contains("$") }
            guard !texts.isEmpty else { return nil }
            return await MainActor.run { LatexCheck.notice(for: texts) }
        }
    }

    /// 批 6（2026-11-12）：画板（只读 + 打开）与全工作区搜索（`MCP-PLAN.md §33–34`）。
    static func registerBoardsAndSearch(into server: MCPServer) {
        let c = server.catalog
        c.register(listBoards())
        c.register(renderBoard())
        c.register(openBoard())
        c.register(searchTool())
        c.register(linksTool())        // 知识关联（`KNOWLEDGE-LINKS-PLAN.md §6`）
        c.register(getSkill())          // 功能与写法说明（按主题，`MCPSkills`，2026-12-12）
        c.register(getAnimReference())  // ```anim 分步演示块（`ANIM-BLOCK-PLAN.md §4.4`）
        c.register(renderAnim())
        c.register(getGraphReference())  // ```grapher 函数图形块（`GRAPHER-BLOCK-PLAN.md §7`）
        c.register(renderGraph())
    }

    /// 批 4：习题（`EXERCISE-PLAN.md §3`，2026-10-10）。列表是 `.read`，导入 / 改是 `.write`，删是 `.delete`（先进回收站）。
    static func registerExercises(into server: MCPServer) {
        let c = server.catalog
        c.register(importExercisesTool())
        c.register(listExercisesTool())
        c.register(updateExercisesTool())
        c.register(deleteExercisesTool())
        c.register(listExerciseAttemptsTool())
        c.register(renderExerciseAnswerTool())
        c.register(gradeExerciseAttemptsTool())
        c.register(clearExerciseRecordsTool())   // 2026-11-28：清除做题记录（`EXERCISE-PLAN.md §31`），可成批
        c.register(openExercisesTool())      // 2026-11-12：打开 / 看原题（`EXERCISE-PLAN.md §27`）
        c.register(renderExerciseTool())
    }

    /// 批 1：读取类 + 打开工作区/文档两个导航动作。
    static func registerReading(into server: MCPServer) {
        let c = server.catalog
        c.register(getState(server))
        c.register(listWorkspaces())
        c.register(openWorkspace())
        c.register(listDocuments())
        c.register(openDocument())
        c.register(getDocument())
        c.register(readPages())
    }

    /// 批 2：搜索 / 页图 / 当前视图 / 批注列表 / 跳页 + 资源。
    static func registerViewing(into server: MCPServer) {
        let c = server.catalog
        c.register(searchText())
        c.register(renderPage())
        c.register(getCurrentView())
        c.register(listAnnotations())
        c.register(goto())
        c.register(listMarkdownNotes())
        c.register(readMarkdown())
        c.register(markdownLinks())    // 2026-11-12（`MARKDOWN-NOTES-PLAN.md §16`）
        c.register(openMarkdown())
        c.resources = MCPResources.provider(catalog: c)
    }

    /// 批 3：写入（书签 / 笔记 / 高亮 / 导入 / 建工作区 / 触发 OCR）。全部 `.write`，受设置里的开关管（方案 §9）。
    /// 2026-10-03 加删批注（`.delete`，同受写入开关管，删的先进回收站；方案 §21）。
    static func registerWriting(into server: MCPServer) {
        let c = server.catalog
        c.register(addBookmark())
        c.register(addNote())
        c.register(addHighlight())
        c.register(deleteAnnotations())
        c.register(updateAnnotations())    // 2026-11-12（`MCP-PLAN.md §32`）
        c.register(updateDocument())
        c.register(editMarkdown())
        c.register(updateMarkdown())
        c.register(createMarkdown())   // 2026-11-12（`MARKDOWN-NOTES-PLAN.md §14`）
        c.register(renameMarkdown())   // 2026-11-12（`MARKDOWN-NOTES-PLAN.md §15`）
        c.register(moveMarkdownFolder())   // 2026-11-12（`MARKDOWN-NOTES-PLAN.md §16`）
        c.register(deleteMarkdown())       // .delete：进系统废纸篓
        c.register(addMarkdownImage())     // PDF 页 / 一块 → 笔记里的图
        c.register(importPDFTool())
        c.register(createWorkspace())
        c.register(runOCR())
    }

    // MARK: - 共用的 schema 片段

    /// 读取类工具共用的目标参数（方案 §6.1：都可省略 = key 窗口的活动标签）。
    static var targetProperties: [String: MCPObject] {
        ["document_id": MCPSchema.string("Library document id (UUID) from list_documents / get_state. Omit to use the document in the key window."),
         "path": MCPSchema.string("Absolute path of a PDF file outside any workspace (read-only; nothing is imported). Use either document_id or path."),
         "workspace": MCPSchema.string("Workspace (its .unrd path or its name), only needed when the same document_id exists in several open workspaces.")]
    }

    static var workspaceDTOSchema: MCPObject {
        MCPSchema.object(["id": MCPSchema.string("workspace id"), "name": MCPSchema.string("workspace name"),
                          "path": MCPSchema.string(".unrd path"), "is_mirror": MCPSchema.boolean("offline mirror copy")])
    }

    static func markdownDTOSchema(includeText: Bool) -> MCPObject {
        var properties: [String: MCPObject] = [
            "ref": MCPSchema.string("Markdown note identity: source id plus relative path"),
            "title": MCPSchema.string("note title"),
            "source": MCPSchema.string("note source name"),
            "source_kind": MCPSchema.enumeration(["workspace", "reference", "unknown"], "workspace-owned or referenced external folder"),
            "relative_path": MCPSchema.string("path relative to the note source"),
            "link": MCPSchema.string("unireader:// link that activates this Markdown note"),
            "file_missing": MCPSchema.boolean("the Markdown file cannot be read from disk"),
        ]
        if includeText {
            properties["text"] = MCPSchema.string("current live editor text, including edits not autosaved yet")
            properties["revision"] = MCPSchema.string("SHA-256 revision of text; pass it to update_markdown (or optionally edit_markdown) to prevent overwriting newer edits")
            properties["line_count"] = MCPSchema.integer("lines in text")
        }
        return MCPSchema.object(properties)
    }

    static var documentDTOSchema: MCPObject {
        MCPSchema.object([
            "id": MCPSchema.string("document id"), "title": MCPSchema.string("title"),
            "link": MCPSchema.string("unireader:// link that opens this document (add &page=N or &note=<id> to point inside it)"),
            "page_count": MCPSchema.integer("pages"), "group": MCPSchema.string("group name, empty = ungrouped"),
            "read_page": MCPSchema.integer("last reading position, 1-based"), "read_frac": MCPSchema.number("position inside that page, 0 top … 1 bottom"),
            "last_opened_at": MCPSchema.string("ISO-8601"), "added_at": MCPSchema.string("ISO-8601"),
            "file": MCPSchema.object(["path": MCPSchema.nullable(MCPSchema.string("absolute path or null")), "exists": MCPSchema.boolean("file present"),
                                      "in_workspace": MCPSchema.boolean("copy lives inside the workspace package")]),
            "content_hash": MCPSchema.string("SHA-256 of the file"),
            "open_in": MCPSchema.array(of: MCPSchema.string("session id"), "tabs currently showing it"),
        ])
    }

    // MARK: - 共用的文本拼装

    /// `get_state` 文字结果里一个标签的一行（按 `content_type`；原来只认 PDF 和 Markdown，别的都写成 empty tab，P0-11）。
    static func describeTab(_ t: MCPObject) -> String {
        let title = (t["title"] as? String) ?? "?"
        switch TabContent.Kind(rawValue: (t["content_type"] as? String) ?? "") ?? .empty {
        case .markdown:
            let note = (t["markdown"] as? MCPObject) ?? [:]
            let missing = (note["file_missing"] as? Bool) == true ? " · FILE MISSING" : ""
            return "\((note["title"] as? String) ?? title) — Markdown note\(missing) · note_ref \((note["ref"] as? String) ?? "?")"
        case .pdf:
            let page = (t["page"] as? Int) ?? 0
            let count = (t["page_count"] as? Int) ?? 0
            let missing = (t["file_missing"] as? Bool) == true ? " · FILE MISSING" : ""
            return "\(title) — page \(page)/\(count)\(missing) · document_id \((t["document_id"] as? String) ?? "?")"
        case .board: return "\(title) — board · board_id \((t["board_id"] as? String) ?? "?")"
        case .exercises: return "\(title) — exercises (get_current_view for the question showing)"
        case .schedule: return "\(title) — schedule (list_schedule reads it)"
        case .web: return "\(title) — web page · web_id \((t["web_id"] as? String) ?? "?")"
        case .image: return "\(title) — image · note_ref \((t["note_ref"] as? String) ?? "?")"
        case .empty: return "(empty tab)"
        }
    }

    static func describeDocument(_ d: MCPObject) -> String {
        let title = (d["title"] as? String) ?? "?"
        let id = (d["id"] as? String) ?? "?"
        let pages = (d["page_count"] as? Int) ?? 0
        let read = (d["read_page"] as? Int) ?? 1
        let group = (d["group"] as? String) ?? ""
        let exists = ((d["file"] as? MCPObject)?["exists"] as? Bool) ?? false
        let open = ((d["open_in"] as? [String]) ?? []).isEmpty ? "" : " · open"
        var s = "- \(title) · \(pages) pages · last at page \(read)\(open)"
        if !group.isEmpty { s += " · group “\(group)”" }
        if !exists { s += " · FILE MISSING" }
        s += " · id \(id)"
        return s
    }

    static func describeTOC(_ entries: [MCPObject], depth: Int = 0, into out: inout [String]) {
        for e in entries {
            let indent = String(repeating: "  ", count: depth)
            let title = (e["title"] as? String) ?? ""
            if let p = e["page"] as? Int { out.append("\(indent)- \(title) … p.\(p)") } else { out.append("\(indent)- \(title)") }
            if let kids = e["children"] as? [MCPObject], !kids.isEmpty { describeTOC(kids, depth: depth + 1, into: &out) }
        }
    }
}
