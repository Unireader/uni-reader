import AppKit
import Combine
import UniCore
import UniStore

/// Inspector「Agent」页（清理方案 T18 / WC C3 从 InspectorViewController 拆出）。
extension InspectorViewController {
    // MARK: Agent 页

    /// 头一次切到 Agent 页才建对话视图（视图进窗口时才连 Agent，别让没打开过的窗口白拉起进程）；
    /// 换了工作区 → 模型给的是另一份对话，视图重建。
    func ensureAgentContent() {
        guard AgentPanelModel.shared.enabled else { return }
        guard let folder = workspace.folder else {
            dropAgentView()
            setAgentContent(agentPlaceholder)
            return
        }
        let cwd = folder.deletingLastPathComponent()
        // 换了工作目录 → 模型里换成新的一批对话（旧的结束），外壳也重建
        AgentPanelModel.shared.chats(in: workspace, cwd: cwd)
        if agentView?.cwd != cwd {
            let v = AgentChatsView(workspace: workspace, cwd: cwd, workspaceName: workspace.name)
            agentView = v
            setAgentContent(v)
        } else if agentView?.workspaceName != workspace.name {
            agentView?.workspaceName = workspace.name
        }
    }

    /// 切到这个标签、窗口画出来之前（`ReaderWindowController.tabWillShow`）：Agent 对话把不在前面时攒下的补上。
    func prepareToShow() {
        agentView?.catchUp()
        flushIfShowing()
    }

    /// Agent 页开着时，对话记录滚到哪（切标签时抄给下一个标签，见 `ReaderWindowController.ChromeSnapshot`）。
    var agentScrollSpot: AgentChatsView.ScrollSpot? { tab == .agent ? agentView?.scrollSpot : nil }

    func adoptAgentScroll(_ spot: AgentChatsView.ScrollSpot) {
        guard tab == .agent else { return }
        agentView?.adoptScroll(spot)
    }

    private func setAgentContent(_ v: NSView) {
        guard v.superview !== agentPage else { return }
        for s in agentPage.subviews { s.removeFromSuperview() }
        v.frame = agentPage.bounds
        agentPage.addSubview(v)
    }

    func dropAgentView() {
        agentView?.removeFromSuperview()
        agentView = nil
    }
}
