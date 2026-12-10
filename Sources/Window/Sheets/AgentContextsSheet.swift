import AppKit
import UniCore
import UniStore

/// 「管理上下文」（`ACP-AGENT-PLAN.md §12`）：列出这个工作区存下的 Agent 上下文，看 / 改标题与摘要、删除（先进回收站）、
/// 带到这段对话里。从 Agent 页标题行的「上下文」菜单打开。
/// 列表 / 编辑 / 存删的骨架在 `RecordListSheetController`；摘要是 Agent 写的 Markdown，这里按原文编辑（等宽字体），不渲染。
@MainActor
final class AgentContextsSheetController: RecordListSheetController {
    /// 「带到这段对话」：挂到输入框上（宿主接 `AgentChat.attachContext`）。
    var onAttach: (LibAgentContext) -> Void = { _ in }

    private var contexts: [LibAgentContext] = []
    private let titleField = NSTextField()
    private var summaryView: NSTextView!
    private var attachButton: NSButton!

    override var headlineText: String { L("Agent Contexts") }
    override var captionText: String { L("Summaries of earlier Agent chats, saved in this workspace. Attach one in a new chat with any agent and it can carry on from there.") }
    override var emptyText: String { L("No contexts saved yet. In a chat, choose Save This Chat as a Context.") }
    override var columns: [Column] {
        [Column(id: "title", title: L("Title"), width: 290), Column(id: "agent", title: L("Agent"), width: 110),
         Column(id: "when", title: L("Updated"), width: 140)]
    }
    override var tableHeight: CGFloat { 170 }
    override var changeEvent: WorkspaceEvent? { .agentContextsChanged }
    override var ids: [String] { contexts.map(\.id) }
    override func fetch() { contexts = workspace.agentContexts }

    override func viewDidLoad() {
        super.viewDidLoad()
        table.target = self
        table.doubleAction = #selector(attach)   // 双击一份 = 带到这段对话
    }

    override func cellText(row: Int, column: String) -> String {
        let c = contexts[row]
        switch column {
        case "title": return c.title
        case "agent": return c.agent
        default: return c.updatedAt.formatted(date: .abbreviated, time: .shortened)
        }
    }
    override func cellTooltip(row: Int, column: String) -> String? { column == "title" ? String(contexts[row].summary.prefix(400)) : nil }

    override func editorViews() -> [NSView] {
        titleField.placeholderString = L("Title")
        titleField.delegate = self
        let (tv, box) = plainTextEditor(font: .monospacedSystemFont(ofSize: 12, weight: .regular), height: 240)
        summaryView = tv
        return [SheetKit.fixed(titleField, width: inner), box]
    }
    override func fill(row: Int?) {
        titleField.stringValue = row.map { contexts[$0].title } ?? ""
        summaryView.string = row.map { contexts[$0].summary } ?? ""
    }
    override func setEditable(_ on: Bool) {
        titleField.isEnabled = on
        summaryView.isEditable = on
    }

    override func isDirty(row: Int?) -> Bool {
        guard let row else { return false }
        return titleField.stringValue != contexts[row].title || summaryView.string != contexts[row].summary
    }

    /// 标题空着不存（响一声）；存下后标题按库里规整过的样子。
    override func saveEdit(row: Int) -> Bool {
        let title = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { NSSound.beep(); return false }
        do {
            guard let saved = try workspace.updateAgentContext(id: contexts[row].id, title: title, summary: summaryView.string) else { return true }
            contexts[row] = saved
            return true
        } catch {
            Alerts.report(error, in: view.window)
            return false
        }
    }

    override func meta(row: Int) -> String {
        let c = contexts[row]
        let when = c.updatedAt.formatted(date: .abbreviated, time: .shortened)
        return c.agent.isEmpty ? when : String(format: L("Written by %@ · %@"), c.agent, when)
    }

    override func extraButtons() -> [NSButton] {
        attachButton = NSButton(title: L("Attach to This Chat"), target: self, action: #selector(attach))
        return [attachButton]
    }
    override func updateExtraButtons(selectedRows: [Int]) { attachButton?.isEnabled = selectedRows.count == 1 }

    override func deleteQuestion(rows: [Int]) -> String {
        rows.count == 1 ? String(format: L("Delete the context “%@”?"), contexts[rows[0]].title)
                        : String(format: L("Delete %d contexts?"), rows.count)
    }
    override func trash(rows: [Int]) throws { try workspace.trashAgentContexts(ids: rows.map { contexts[$0].id }) }

    @objc private func attach() {
        guard selectedRows.count == 1, commitEdits() else { return }
        guard let row = selectedRows.first, let c = workspace.agentContext(id: contexts[row].id) else { return }
        onAttach(c)
        dismiss(nil)
    }
}
