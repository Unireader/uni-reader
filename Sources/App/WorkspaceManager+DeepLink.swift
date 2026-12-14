import Foundation
import UniCore

extension WorkspaceManager {
    /// 指到这个工作区里某处的 `unireader://` 链接：工作区路径与 id 必带，其余按需（`page` 对外 1 起）。
    /// 阅读区「复制链接」、笔记里补全插入的链接、MCP 各 DTO 的 `link`、Agent 的上下文、网页查询都走这一份
    /// （清理方案 §2.3 第 2 条：原来阅读区和补全借 `MCPFacade.shared.link`，另有几处各自手拼路径和 id）。
    func deepLink(doc: String? = nil, page: Int? = nil, frac: Double? = nil, note: UUID? = nil,
                  markdown: String? = nil, exercise: String? = nil) -> DeepLink {
        // 习题走短写法（工作区 UUID + 题 id 前 8 位，2026-12-12 用户定）
        if let exercise, doc == nil, markdown == nil { return exerciseLink(exercise) }
        return DeepLink(workspacePath: folder?.path, workspaceId: store?.workspaceId, documentId: doc, markdownId: markdown,
                 exerciseId: exercise, page: page, frac: frac, noteId: note)
    }
}
