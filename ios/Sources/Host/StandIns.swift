import Foundation
import UniCore

// Mac 上有、iOS 第一版还没有的功能：共用代码会问到它们，这里给出「没有」的答案。
// 做到哪一项就把哪一项换成真的（docs/IOS-PLAN.md §5）。

/// 离线副本（移动硬盘上的工作区在本机留一份）：iOS 上工作区都在 App 自己的目录里，用不上。
@MainActor
final class MirrorMonitor {
    init(workspace: WorkspaceManager) {}
    func stop() {}
    func refresh() {}
    func mirrorDropped() {}
}

/// 语义搜索的索引（Mac 用 MLX 算向量）：第一版没有，块向量也就不往服务器传。
@MainActor
enum SearchService {
    static func index(for ws: WorkspaceManager) -> SearchIndex? { nil }
}

/// Markdown 笔记编辑器里还没存盘的笔记（同步时要绕开它们）：iOS 版还没有编辑器，恒为空。
@MainActor
enum MarkdownDocView {
    static func unsavedRefs(of ws: WorkspaceManager) -> [NoteRef] { [] }
}

/// 网页课件的显示（Mac 用 WKWebView 开成标签）：iOS 版还没有，删网页时也就没有「上次看到哪」要忘。
@MainActor
enum WebDocView {
    static func forgetRememberedState(webId: String) {}
}
