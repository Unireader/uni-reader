import Foundation

/// 笔记正文里点了一条链接，App 该怎么办（编辑区 ⌘ 点、只读处直接点、批注气泡里点；清理方案 P0-10）。
/// 点击处直接把解析好的 `LinkTarget` 交给打开它的地方——别再拼成字符串让接收方拆（原来拼成 `pdf:<id>#<页>`，接收方认不出，点了没反应）。
public enum NoteLinkClick: Equatable {
    /// 本工作区的笔记 / 书 / 书页 / 批注。
    case target(LinkTarget)
    /// 带 scheme 的地址（http、unireader://…）：交给系统（unireader:// 由本 App 自己接）。
    case external(URL)

    /// - `kind`：`.wiki` = `[[…]]` 里那一串（含 `#…` 与 `|别名`）；`.url` = `[文字](地址)` 的地址。
    /// - `resolve`：`[[…]]` 的认法（`NoteIndex.target(for:)`）。
    /// - 返回 nil = 认不出（交回引擎包按默认处理）。相对路径（`[文字](某篇.md)`）按笔记名 / 书名试一次。
    public static func resolve(kind: KnowledgeLinks.Occurrence.Kind, target: String,
                               _ resolve: (String) -> LinkTarget?) -> NoteLinkClick? {
        switch kind {
        case .wiki:
            return resolve(target).map(NoteLinkClick.target)
        case .url:
            if let url = URL(string: target), url.scheme != nil { return .external(url) }
            var name = target.removingPercentEncoding ?? target
            if name.lowercased().hasSuffix(".md") { name.removeLast(3) }
            return resolve(name).map(NoteLinkClick.target)
        }
    }
}
