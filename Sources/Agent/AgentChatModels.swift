import ACPModel
import Combine
import Foundation
import ImageIO
import UniCore
import UniformTypeIdentifiers
import UniStore

/// 发给 Agent 的「用户此刻在看什么」。每次发消息时现取（不缓存），变了才随消息带上。
struct AgentReaderContext: Equatable {
    struct MarkdownNote: Equatable {
        var ref: String
        var title: String
        var sourceName: String
        var sourceKind: String
        var relativePath: String
        var link: String
    }

    /// 活动标签是习题（练习页）时：哪一组、第几题、答没答（`EXERCISE-PLAN.md §27`）。只带身份，题目内容 Agent 用
    /// `get_current_view` 读；翻到别的题 / 交了卷就和上次不一样，下一条消息重新带上。
    struct ExerciseTab: Equatable {
        var group: String
        var list: Bool
        var position: Int
        var count: Int
        var exerciseId: String?
        var number: String = ""
        var kind: String = ""
        /// 「12」或跨页的「12–13」（1 起）。
        var pages: String = ""
        var book: String = ""
        var documentId: String?
        var answered = false
        var selected = 0
    }

    var workspaceName: String
    /// 工作区 `.unrd` 包本身（Agent 的工作目录是它的上一级）。
    var workspaceFolder: URL
    /// MCP 的 `window_id` / `session_id`（标签）——给 Agent 精确指定目标用。
    var windowId: UUID?
    var tabId: UUID?
    var documentId: String?
    var docTitle: String
    /// 0 起（发给 Agent 时换成 1 起，与 MCP 一致）。
    var page: Int
    var pageCount: Int
    /// 活动标签是整篇 Markdown 笔记时非 nil；与 `documentId` 互斥。
    var markdown: MarkdownNote?
    /// 活动标签是习题时非 nil（与上面两样互斥）。
    var exercise: ExerciseTab? = nil
    /// 活动标签是日程时 = 看的那一天（`YYYY-MM-DD`；与上面几样互斥，`SCHEDULE-PLAN.md §7`）。
    var scheduleDay: String? = nil
    /// 日程页选中的那一件（id、标题）。
    var scheduleItemId: String? = nil
    var scheduleItemTitle = ""
    /// 活动标签是画板 / 网页 / 图片时：种类、标题、id（画板 board_id、网页 web_id、图片 note_ref）。与上面几样互斥。
    struct OtherTab: Equatable {
        var kind: TabContent.Kind
        var title: String
        var id: String
    }
    var otherTab: OtherTab? = nil

    /// Agent 的工作目录 = 工作区包所在的目录（用户 2026-09-18 定）。
    var cwd: URL { workspaceFolder.deletingLastPathComponent() }

    /// 上下文块正文（英文：给模型看的；标签对见 `AgentTranscript.contextOpen`，回放时据此剔掉）。
    var promptText: String {
        let pkg = workspaceFolder.lastPathComponent
        var lines = [
            AgentTranscript.contextOpen,
            "The user is talking to you from the Agent panel of UniReader, a PDF and Markdown note reader. Reply in the user's language.",
            "Workspace: \(workspaceName). Its library lives in the package \"\(pkg)\" inside your working directory. Never read or modify files inside that .unrd package directly; use the unireader MCP tools for anything in the library (documents, pages, notes, highlights, bookmarks).",
        ]
        if let markdown {
            var s = AgentSentContext.Marker.markdown + "\"\(markdown.title)\" (note_ref \(markdown.ref), source \"\(markdown.sourceName)\" [\(markdown.sourceKind)], relative_path \"\(markdown.relativePath)\")"
            if let tabId { s += ", reader tab session_id \(tabId.uuidString)" }
            if let windowId { s += ", window_id \(windowId.uuidString)" }
            lines.append(s + ".")
            lines.append("Use the unireader read_markdown tool to read the note's current live text (outline / search / line ranges for long notes). To modify it, use edit_markdown with exact old_text copied from read_markdown; use update_markdown only to rewrite the whole note. Never edit the file directly.")
            lines.append("link \(markdown.link)")
            lines.append(Self.noteKinds + " The current tab is a Markdown note, so \"note\" (笔记) without a kind means a Markdown note, most likely this one.")
        } else if let ex = exercise {
            var s = AgentSentContext.Marker.exercises + " (习题), the group \"\(ex.group)\" in the \(ex.list ? "list" : "practice") view"
            if let id = ex.exerciseId {
                s += ", question \(ex.position) of \(ex.count): exercise_id \(id), a \(ex.kind) question"
                if !ex.number.isEmpty { s += " numbered \(ex.number)" }
                if !ex.pages.isEmpty { s += " on page \(ex.pages)" }
                if let d = ex.documentId { s += " of \"\(ex.book)\" (document_id \(d))" }
                s += ex.answered ? "; an answer is showing for it" : "; the user has not answered it yet"
            } else {
                s += ", no question to show"
            }
            if ex.list, ex.selected > 0 { s += "; \(ex.selected) selected in the list" }
            if let tabId { s += ", reader tab session_id \(tabId.uuidString)" }
            if let windowId { s += ", window_id \(windowId.uuidString)" }
            lines.append(s + ".")
            lines.append("\"This question\" (这道题 / 这题) means that one. get_current_view gives it in full with the answer showing and its attempt_id (to grade it with grade_exercise_attempts); render_exercise shows it as printed (figures); open_exercises moves the user to another question or group.")
            lines.append(Self.noteKinds + " If the user says \"note\" (笔记) about this question, they probably mean its own note (update_exercises note); otherwise ask which one.")
        } else if let day = scheduleDay {
            var s = AgentSentContext.Marker.schedule + " (日程), looking at \(day)"
            if let id = scheduleItemId { s += ", the item \"\(scheduleItemTitle)\" (item_id \(id)) selected" }
            if let tabId { s += ", reader tab session_id \(tabId.uuidString)" }
            if let windowId { s += ", window_id \(windowId.uuidString)" }
            lines.append(s + ".")
            lines.append("Read the schedule with list_schedule; plan with add_schedule_items (a plan groups the items it adds), change, reschedule or tick items off with update_schedule_items; open_schedule shows the user a day or an item. workspace_stats gives counts (progress, exercises, practice) without reading everything.")
            lines.append(Self.noteKinds + " If the user says \"note\" (笔记) without a kind, ask which one.")
        } else if let documentId {
            var s = AgentSentContext.Marker.document + "\"\(docTitle)\" (document_id \(documentId)), page \(page + 1) of \(pageCount)"
            if let tabId { s += ", reader tab session_id \(tabId.uuidString)" }
            if let windowId { s += ", window_id \(windowId.uuidString)" }
            lines.append(s + ".")
            lines.append(Self.noteKinds + " The current tab is a PDF, so \"note\" (笔记) without a kind means a text note on this document.")
        } else if let t = otherTab {
            let s: String
            switch t.kind {
            case .board: s = AgentSentContext.Marker.board + " (画板笔记) \"\(t.title)\" (board_id \(t.id)); render_board shows it as an image (read the handwriting), open_board shows it to the user"
            case .web: s = AgentSentContext.Marker.web + " (网页课件) \"\(t.title)\" (web_id \(t.id)); read_web_page reads it, update_web_page changes it"
            default: s = AgentSentContext.Marker.image + " \"\(t.title)\" (note_ref \(t.id)), an image file in a note source"
            }
            var line = s
            if let tabId { line += ", reader tab session_id \(tabId.uuidString)" }
            if let windowId { line += ", window_id \(windowId.uuidString)" }
            lines.append(line + ".")
            lines.append(Self.noteKinds + " If the user says \"note\" (笔记) without a kind, ask which one.")
        } else {
            lines.append("No document is open in the reader right now.")
            lines.append(Self.noteKinds + " If the user says \"note\" (笔记) without a kind, ask which one.")
        }
        lines.append(MCPGuidance.math)   // 同 `noteKinds`：MCP 说明里有，但不是每个 Agent 都读
        lines.append(MCPGuidance.graphs)
        lines.append(MCPGuidance.animations)
        lines.append(MCPGuidance.exercises)
        lines.append(Self.contexts)
        lines.append(AgentTranscript.contextClose)
        return lines.joined(separator: "\n")
    }

    /// 两种笔记的区别（2026-10-05 用户：Agent 要分清文字笔记和 Markdown 笔记）。只说「笔记」时按当前标签页猜（用户定），
    /// 上面按标签页各接一句。MCP 的 `instructions` 里也写了一遍，但不是每个 Agent 都读它，这里再带上。

    /// Agent 上下文（`ACP-AGENT-PLAN.md §12`）：用户说「接着上次存的那个」时 Agent 该去哪找。理由同上。
    private static let contexts = "Agent contexts (Agent 上下文) are handoff summaries of earlier conversations, possibly with other agents, saved in this workspace. When the user asks to continue earlier work or mentions a saved context, find it with list_agent_contexts and read it with read_agent_context. The user saves one from the panel's Contexts menu; call save_agent_context only when the user asks you to."

    private static let noteKinds = "UniReader has two kinds of notes: a text note (批注 / 文字笔记) is pinned to a spot on a PDF page — the user makes one with right-click › Add Note Here, or by selecting text and adding a note (tools: add_note, list_annotations, delete_annotations); a Markdown note (Markdown 笔记) is a separate .md file opened in its own tab (tools: list_markdown_notes, read_markdown, edit_markdown, create_markdown for a new note — use it instead of writing .md files yourself — rename_markdown / move_markdown_folder / delete_markdown to rename, move or delete, markdown_links for links and backlinks). To find anything in the workspace (PDF text, notes, annotations, exercises) call search first. Notes link to PDF pages with [[book title#page=12]]; the links tool shows what is connected to a note, page or annotation."
}

/// Agent 发来的一次权限请求，等用户在面板里点选项。
struct AgentPermissionAsk: Identifiable {
    struct Option: Identifiable { let id: String; let name: String; let kind: String }
    let id = UUID()
    let title: String
    let detail: String
    let options: [Option]
    let resume: (RequestPermissionResponse) -> Void
}

/// 输入框上挂着的一份已存上下文（随下一句话带过去）。`id` 是挂上去这一次的，同一份挂两次也分得开。
struct AgentHandoff: Identifiable {
    let id = UUID()
    let context: LibAgentContext
}

/// 回答中按回车排上队的一句话（连同当时挂在输入框上的图片、`@` 的文件），这一轮答完依次发出去。
struct AgentQueuedMessage: Identifiable {
    let id = UUID()
    var text: String
    var mentions: [AgentMention]
    var images: [AgentImage]
}

/// 会话里可调的一项配置（模型、推理强度……Agent 给什么就列什么）。
struct AgentConfigItem: Identifiable {
    enum Kind {
        case select(current: String, options: [(value: String, name: String)])
        case toggle(Bool)
    }
    let id: String
    let name: String
    let kind: Kind
}
