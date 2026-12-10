import AppKit
import UniCore
import UniStore

/// 「管理记忆」（`ACP-AGENT-PLAN.md §21`）：列出这个工作区的 Agent 记忆，看 / 改正文、自己加一条、删除（先进回收站）。
/// 从 Agent 页标题行的「上下文」菜单打开。记忆随每段新对话的第一句话自动带给 Agent。
/// 列表 / 编辑 / 存删的骨架在 `RecordListSheetController`；正文是 Markdown，这里按原文编辑，不渲染。
@MainActor
final class AgentMemoriesSheetController: RecordListSheetController {
    private var memories: [LibAgentMemory] = []
    private var contentView: NSTextView!

    override var headlineText: String { L("Agent Memories") }
    override var captionText: String { L("Short facts agents keep for later chats in this workspace. They are attached to the first message of every new chat.") }
    override var emptyText: String { L("No memories yet. Agents save what is worth remembering as you chat; you can also add one.") }
    override var columns: [Column] {
        [Column(id: "memory", title: L("Memory"), width: 290), Column(id: "agent", title: L("Agent"), width: 110),
         Column(id: "when", title: L("Updated"), width: 140)]
    }
    override var changeEvent: WorkspaceEvent? { .agentMemoriesChanged }
    override var ids: [String] { memories.map(\.id) }
    override func fetch() { memories = workspace.agentMemories }

    override func cellText(row: Int, column: String) -> String {
        let m = memories[row]
        switch column {
        case "memory": return AgentMemoryText.title(m.content)
        case "agent": return m.agent
        default: return m.updatedAt.formatted(date: .abbreviated, time: .shortened)
        }
    }
    override func cellTooltip(row: Int, column: String) -> String? { column == "memory" ? String(memories[row].content.prefix(400)) : nil }

    override func editorViews() -> [NSView] {
        let (tv, box) = plainTextEditor(font: .systemFont(ofSize: NSFont.systemFontSize), height: 120)
        contentView = tv
        return [box]
    }
    override func fill(row: Int?) { contentView.string = row.map { memories[$0].content } ?? "" }
    override func setEditable(_ on: Bool) { contentView.isEditable = on }
    override func focusEditor() { view.window?.makeFirstResponder(contentView) }

    override func isDirty(row: Int?) -> Bool {
        let text = contentView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let row else { return !text.isEmpty }
        return text != memories[row].content
    }

    override func saveEdit(row: Int) -> Bool {
        do {
            guard let saved = try workspace.updateAgentMemory(id: memories[row].id, content: contentView.string) else { return true }   // 已被删掉
            memories[row] = saved
            return true
        } catch {
            Alerts.report(error, in: view.window)
            return false
        }
    }

    override var newRecordTitle: String? { L("New Memory") }
    override var newRecordMeta: String { L("New memory") }
    override func saveNew() -> Bool {
        do { try workspace.addAgentMemory(content: contentView.string, agent: ""); return true } catch {
            Alerts.report(error, in: view.window)
            return false
        }
    }

    override func meta(row: Int) -> String {
        let m = memories[row]
        let when = m.updatedAt.formatted(date: .abbreviated, time: .shortened)
        return m.agent.isEmpty ? when : String(format: L("Written by %@ · %@"), m.agent, when)
    }

    override func deleteQuestion(rows: [Int]) -> String {
        rows.count == 1 ? String(format: L("Delete the memory “%@”?"), AgentMemoryText.title(memories[rows[0]].content))
                        : String(format: L("Delete %d memories?"), rows.count)
    }
    override func trash(rows: [Int]) throws { try workspace.trashAgentMemories(ids: rows.map { memories[$0].id }) }
}
