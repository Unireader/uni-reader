import Foundation
import UniCore

/// 全工作区搜索索引的入口（清理方案 §2.3 第 3 条）：打开某个工作区的索引、在后台对一遍账、设置页的预热 / 重建 / 状态。
/// 原来「认索引 id + 开索引」两行在 9 处各写一遍，「抄来源清单 + 后台对账」在 ⌘P 与 `[[` 补全各写一遍，
/// 预热 / 重建 / 状态挂在 `MCPFacade` 上——设置页、工作区登记、本机语义搜索都得反过来依赖 MCP 层。
@MainActor
enum SearchService {
    /// 打开这个工作区的索引（同一个工作区共用一份，`SearchIndex.shared`）。工作区还没有身份 → nil；库文件打不开 → 抛错。
    static func openIndex(for ws: WorkspaceManager) throws -> SearchIndex? {
        guard let id = SearchSources.indexID(ws) else { return nil }
        return try SearchIndex.shared(workspaceID: id)
    }

    /// 同上，打不开也当没有（只是顺手用一下索引的地方）。`refreshInBackground`：顺带在后台把索引对一遍（不等），
    /// 刚改的笔记 / 新加的批注也能搜到——⌘P 与 `[[` 补全每个面板第一次搜时用。
    static func index(for ws: WorkspaceManager, refreshInBackground: Bool = false) -> SearchIndex? {
        guard let index = try? openIndex(for: ws) else { return nil }   // try? 把「没身份 = nil」与「打不开」并成一个 nil
        if refreshInBackground { refresh(index, ws) }
        return index
    }

    private static func refresh(_ index: SearchIndex, _ ws: WorkspaceManager) {
        let sources = SearchSources.all(for: ws), embedder = SemanticSearchSettings.current()
        Task { _ = await index.refresh(sources, budget: 0, embedder: embedder) }
    }

#if os(macOS)   // iOS 上没有这几样（设置页的预热 / 重建 / 状态）
    // MARK: 设置页 / 语义搜索开关 / 工作区登记用

    /// 开着的各工作区：要进索引的来源与它们的索引。
    private static func openIndexes() -> [(index: SearchIndex, sources: [SearchIndex.Source])] {
        WorkspaceRegistry.shared.openManagers.compactMap { ws in
            index(for: ws).map { ($0, SearchSources.all(for: ws)) }
        }
    }

    /// 让开着的工作区在后台把索引（和语义搜索打开时的向量）建起来，等它们这一轮做完。设置里改了语义搜索、模型装好时调。
    static func warmUpOpenWorkspaces() async {
        let embedder = SemanticSearchSettings.current()
        for x in openIndexes() { _ = await x.index.refresh(x.sources, budget: 0, embedder: embedder) }
    }

    /// 整个丢掉重建（设置 › Agent › 搜索 › 重建索引）。
    static func rebuildOpenWorkspaces() async {
        for x in openIndexes() { await x.index.reset() }
        await warmUpOpenWorkspaces()
    }

    /// 设置页那一行：key 窗口的工作区（没有就第一个开着的）的索引状态。
    static func status() async -> String {
        let key = AppDelegate.shared?.frontmostReader?.workspace
        guard let ws = key ?? WorkspaceRegistry.shared.openManagers.first, let index = index(for: ws) else {
            return L("No workspace is open")
        }
        let stats = await index.stats, p = await index.progress, e = await index.embedProgress
        let vectors = await index.vectorCount
        var s = stats.chunks == 0 && !p.building ? L("Not built yet")
            : (SemanticSearchSettings.enabled
               ? String(format: L("%@: %d pieces of text, %d with vectors"), ws.name, stats.chunks, vectors)
               : String(format: L("%@: %d pieces of text"), ws.name, stats.chunks))
        if p.building || e.running { s += " · " + L("building…") }
        if SemanticSearchSettings.unavailableReason != nil { s += "\n" + L("Search by meaning waits for the model to be downloaded.") }
        if let err = e.lastError ?? p.lastError { s += "\n" + String(format: L("Last error: %@"), err) }
        return s
    }
#endif
}
