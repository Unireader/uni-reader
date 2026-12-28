import ACPModel
import AppKit
import Combine
import UniCore
import UniformTypeIdentifiers

// MARK: - 菜单（面板标题行的几枚按钮）

@MainActor
enum AgentMenus {
    /// 历史对话（按工作目录过滤；无标题的空会话不列）。
    static func history(_ chat: AgentChat) -> NSMenu {
        let m = NSMenu()
        if chat.history.isEmpty {
            let i = NSMenuItem(title: L("No earlier chats"), action: nil, keyEquivalent: "")
            i.isEnabled = false
            m.addItem(i)
        }
        for s in chat.history.prefix(30) {
            let i = ClosureMenuItem(AgentChat.sessionLabel(s)) { [weak chat] in chat?.load(s) }
            i.state = s.sessionId.value == chat.sessionId ? .on : .off
            m.addItem(i)
        }
        return m
    }

    /// 上下文（`ACP-AGENT-PLAN.md §12`）：让 Agent 把这段对话写成交接摘要存进工作区；已存的点一下 = 挂到输入框上、
    /// 随下一句话带过去（再点一下取下）；「管理上下文…」看 / 改 / 删。
    static func contexts(_ chat: AgentChat, manage: @escaping () -> Void, memories: @escaping () -> Void) -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        let save = ClosureMenuItem(L("Save This Chat as a Context")) { [weak chat] in chat?.saveContext() }
        save.image = NSImage(systemSymbolName: "tray.and.arrow.down", accessibilityDescription: nil)
        save.subtitle = String(format: L("%@ writes a summary of this chat; any agent can carry on from it."), chat.agentName)
        save.isEnabled = chat.canSaveContext
        m.addItem(save)
        let saved = chat.workspaceProvider()?.agentContexts ?? []
        m.addItem(.separator())
        m.addItem(.sectionHeader(title: L("Attach to Your Next Message")))
        if saved.isEmpty {
            let i = NSMenuItem(title: L("No saved contexts"), action: nil, keyEquivalent: "")
            i.isEnabled = false
            m.addItem(i)
        }
        let attached = Set(chat.handoffs.map(\.context.id))
        for c in saved.prefix(30) {
            let on = attached.contains(c.id)
            let i = ClosureMenuItem(c.title) { [weak chat] in
                guard let chat else { return }
                if on { chat.handoffs.filter { $0.context.id == c.id }.forEach { chat.removeHandoff($0.id) } }
                else { chat.attachContext(c) }
            }
            let when = c.updatedAt.formatted(date: .abbreviated, time: .omitted)
            i.subtitle = c.agent.isEmpty ? when : "\(c.agent) · \(when)"
            i.state = on ? .on : .off
            i.isEnabled = chat.sessionId != nil
            m.addItem(i)
        }
        m.addItem(.separator())
        let manageItem = ClosureMenuItem(L("Manage Contexts…"), action: manage)
        manageItem.isEnabled = chat.workspaceProvider() != nil
        m.addItem(manageItem)
        // 工作区记忆（`ACP-AGENT-PLAN.md §21`）：Agent 记下的长期备忘，每段新对话自动带上
        m.addItem(.separator())
        let count = chat.workspaceProvider()?.agentMemories.count ?? 0
        let memoryItem = ClosureMenuItem(L("Manage Memories…"), action: memories)
        memoryItem.image = NSImage(systemSymbolName: "brain", accessibilityDescription: nil)
        memoryItem.subtitle = count == 0 ? L("Agents save facts worth remembering here; every new chat gets them.")
                                         : String(format: L("%d memories, attached to every new chat"), count)
        memoryItem.isEnabled = chat.workspaceProvider() != nil
        m.addItem(memoryItem)
        return m
    }

    /// 面板本身的设置：跟随 Agent。
    static func options() -> NSMenu {
        let panel = AgentPanelModel.shared
        let m = NSMenu()
        let follow = ClosureMenuItem(L("Follow Agent")) { panel.setFollow(!panel.follow) }
        follow.state = panel.follow ? .on : .off
        m.addItem(follow)
        return m
    }

    /// 模式（审批方式）：Kimi 的三档给本地化名字与说明，认不出的 id 用 Agent 给的名字。
    static func modeInfo(_ m: ModeInfo) -> (name: String, detail: String, icon: String) {
        switch m.id {
        case "default": return (L("Ask Every Time"), L("Tools run only after you approve them."), "hand.raised")
        case "plan": return (L("Plan Only"), L("Read-only: the agent plans but runs no tools."), "list.bullet.clipboard")
        case "auto": return (L("Approve for Me"), L("Safe operations are approved automatically."), "checkmark.shield")
        case "dontAsk": return (L("Never Ask"), L("Only pre-approved tools run; everything else is denied."), "nosign")
        case "auto-edit", "acceptEdits", "accept-edits": return (L("Approve Edits"), L("File edits are approved automatically; commands still ask."), "pencil.line")
        case "yolo", "bypassPermissions": return (L("Approve Everything"), L("Every tool runs without asking."), "exclamationmark.shield")
        default: return (m.name, m.description ?? "", "slider.horizontal.3")
        }
    }
}
