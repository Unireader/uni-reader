import Foundation
import UniCore

/// 全工作区搜索（MCP `search`，`SEARCH-PLAN.md`）的主线程那一半：认工作区、抄下来源清单；查完给命中补链接。
extension MCPFacade {

    func searchPrepare(workspacePath: String?) throws -> (index: SearchIndex, sources: [SearchIndex.Source], ws: WorkspaceManager) {
        let ws = try manager(workspacePath: workspacePath)
        let opened: SearchIndex?
        do { opened = try SearchService.openIndex(for: ws) }
        catch { throw MCPToolError("cannot open the search index: \(error)") }
        guard let index = opened else { throw MCPToolError("the workspace is not open") }
        return (index, SearchSources.all(for: ws), ws)
    }

    /// 命中 → DTO（带 `unireader://` 链接；笔记 / 批注 / 习题的身份字段各给各的）。
    func searchHitDTO(_ ws: WorkspaceManager, _ h: SearchIndex.Hit, terms: [String]) -> MCPObject {
        var o: MCPObject = ["kind": h.kind, "title": h.title, "snippet": SearchText.snippet(h.body, terms: terms),
                            "score": (h.score * 1000).rounded() / 1000]
        switch h.chunkKind {
        case .pdf?:
            let page = PageNo.external(h.page ?? 0)
            o["document_id"] = h.owner
            o["page"] = page
            o["link"] = link(ws, doc: h.owner, page: page)
        case .markdown?:
            o["note_ref"] = h.owner
            o["line"] = h.line ?? 1
            if !h.heading.isEmpty { o["heading"] = h.heading }
            o["link"] = link(ws, markdown: h.owner)
        case .annotation?:
            let page = PageNo.external(h.page ?? 0)
            o["document_id"] = h.owner
            o["page"] = page
            o["annotation_id"] = h.sub
            o["annotation_kind"] = h.heading
            o["link"] = link(ws, doc: h.owner, page: page, note: UUID(uuidString: h.sub))
        case .exercise?:
            o["exercise_id"] = h.owner
            if let d = h.docID { o["document_id"] = d }
            if let p = h.page { o["page"] = PageNo.external(p) }
            if !h.heading.isEmpty { o["chapter"] = h.heading }
            o["link"] = link(ws, exercise: h.owner)
        case .context?:
            o["context_id"] = h.owner
            if !h.heading.isEmpty { o["agent"] = h.heading }
        case .memory?:
            o["memory_id"] = h.owner
            if !h.heading.isEmpty { o["agent"] = h.heading }
        case .conversation?:
            o["conversation_id"] = h.owner
            o["turn"] = h.line ?? 1
            if !h.heading.isEmpty { o["agent"] = h.heading }
        case nil: break
        }
        return o
    }
}
