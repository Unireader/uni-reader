#if os(macOS)
import AppKit
#else
import UIKit   // iOS 版也编这个文件（docs/IOS-PLAN.md §3）
#endif
import MarkdownEngineNative
import UniCore

// MARK: - 给引擎

extension WorkspaceWikiIndex {
    /// 引擎排版时问的：`[[目标]]`（别名已去掉，可带 `#小节`）在不在、显示什么、悬停提示。
    /// 解析不到 → 画成灰色断链（老文件里残留的 `[[名字|<uuid>]]` 也走这里，不报错）。
    func wikiInfo(for target: String) -> MDWikiInfo {
        switch self.target(for: target) {
        case .document(_, let p?)?:
            // 书页链接只显示页码（2026-11-16 用户定：`[[书名#page=152]]` 显示成 `p.152`，悬停看书名）；
            // 只改显示，正文原样，光标进链接照样露出原文（红线 9）。引擎只在没写别名时用这个显示文字。
            let book = target.components(separatedBy: "#").first ?? target
            return MDWikiInfo(exists: true, display: "p.\(p + 1)", tooltip: book + " · " + String(format: L("Page %d"), p + 1))
        case nil:
            return MDWikiInfo(exists: false)
        default:
            return MDWikiInfo(exists: true)
        }
    }
}

/// 笔记里的图片与链接（编辑区、气泡共用）。
enum NoteMarkdownLinks {
    /// 笔记里的图片：先按笔记所在目录找（引擎包自带的规则：相对 `baseURL`、绝对路径、`file:` / `http(s):`），
    /// 找不到再用工作区附件的找法（`![[图.png]]`：先按相对路径、再按文件名全库找，同 Obsidian）。
    static func noteImages(engine: MDEngine, baseURL: URL?, wiki: WorkspaceWikiIndex?) -> MDImageLoader {
        let loader = MDImageLoader(engine: engine)
        loader.baseURL = baseURL
        loader.resolve = { [weak loader, weak wiki] source, _ in
            if let u = loader?.builtInResolve(source), !u.isFileURL || FileManager.default.fileExists(atPath: u.path) {
                return u
            }
            let name = (source.removingPercentEncoding ?? source).trimmingCharacters(in: .whitespaces)
            return wiki?.fileURL(for: name)
        }
        return loader
    }

    /// 笔记正文里点了链接（编辑区 ⌘ 点、只读处直接点、批注气泡里点），解析规则在 `NoteLinkClick`（UniCore，有测试）：
    ///  · `[[…]]` / 相对路径（`[文字](某篇.md)`）→ 本工作区的笔记 / 书 / 书页 / 批注，**解析好的 `LinkTarget`** 交给 `open`；
    ///  · 带 scheme 的地址（http、unireader://…）→ 交给系统（unireader:// 由本 App 自己接）。
    /// 返回 true = 接手了；false = 让引擎包按默认处理（找不到就响一声）。
    static func openNoteLink(_ link: MDEngine.Link, wiki: WorkspaceWikiIndex?, open: (LinkTarget) -> Void) -> Bool {
        openLink(kind: link.kind == .wiki ? .wiki : .url, target: link.target, wiki: wiki, open: open)
    }

    /// 同上，拆开传（界面测试直接调：引擎的 `Link` 在包外造不出来）。
    static func openLink(kind: KnowledgeLinks.Occurrence.Kind, target: String, wiki: WorkspaceWikiIndex?,
                         open: (LinkTarget) -> Void) -> Bool {
        guard let wiki else { return false }
        switch NoteLinkClick.resolve(kind: kind, target: target, { wiki.target(for: $0) }) {
        case .target(let t)?: open(t)
        case .external(let url)?:
#if os(macOS)
            NSWorkspace.shared.open(url)
#else
            UIApplication.shared.open(url)
#endif
        case nil: return false
        }
        return true
    }
}
