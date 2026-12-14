import Foundation

/// 「数据升级」的一项：笔记里的习题长链接改成短写法（2026-12-12 用户定：菜单「数据升级」里手动做，Mac 和安卓都要；
/// 短写法见 `URL-SCHEME-PLAN.md §7`）。
///
/// `unireader://open?ws=<长路径>&wsid=…&ex=<36 位 id>` → `unireader://open?wsid=<本工作区 UUID>&ex=<前 8 位>`（`redo` 照留）。
/// 🔴 只换这一条地址，正文别的字一个不动（红线 ⑨ 的例外，只在用户从菜单点了才做）。不改的：
/// 代码块 / 行内代码里的；带别的定位参数的（`doc` / `md` / `note` / `page` …，那不只是一道题）；
/// 指明了别的工作区的（`wsid` 不是本工作区）；本工作区里认不出这道题的（别把链接改坏）；已经是短写法的。
/// 安卓 `local/exercise/ExLinkUpgrade.kt` 逐条照抄（两边单测用同一组例子）。
public enum ExerciseLinkUpgrade {

    /// 每道题在链接里写几位：前 8 位；跟别的题撞了加长到 12 位，再撞写全长（同 `WorkspaceManager.exerciseLink`）。
    /// 键是大写的完整 id。
    public static func shortIds(_ ids: [String]) -> [String: String] {
        let all = ids.map { $0.uppercased() }
        var out: [String: String] = [:]
        for len in [8, 12, 36] {
            let rest = all.filter { out[$0] == nil }
            var count: [String: Int] = [:]
            for id in all { count[String(id.prefix(len)), default: 0] += 1 }
            for id in rest where count[String(id.prefix(len))] == 1 || len == 36 { out[id] = String(id.prefix(len)) }
        }
        return out
    }

    /// 改写一段正文。`shortIds` 来自 `shortIds(_:)`（本工作区全部题）；没有要改的 → nil。
    public static func rewrite(_ text: String, workspaceId: String, shortIds: [String: String]) -> (text: String, count: Int)? {
        guard text.contains("unireader://"), !workspaceId.isEmpty else { return nil }
        let ns = text as NSString
        let guarded = MarkdownLink.protectedRanges(text)
        var out = text as NSString
        var count = 0
        // 从后往前换，前面的位置不受影响
        for m in KnowledgeLinks.urlRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed()
        where !guarded.contains(where: { NSIntersectionRange($0, m.range).length > 0 }) {
            let old = ns.substring(with: m.range)
            guard let new = upgraded(old, workspaceId: workspaceId, shortIds: shortIds) else { continue }
            out = out.replacingCharacters(in: m.range, with: new) as NSString
            count += 1
        }
        return count > 0 ? (out as String, count) : nil
    }

    /// 一条地址该改成什么；不改 → nil。
    static func upgraded(_ raw: String, workspaceId: String, shortIds: [String: String]) -> String? {
        guard let url = URL(string: raw), let link = try? DeepLink.parse(url), let ex = link.exerciseId,
              link.markdownId == nil, link.documentId == nil, link.noteId == nil, link.page == nil, link.frac == nil,
              link.contentHash == nil else { return nil }
        if let w = link.workspaceId, w.caseInsensitiveCompare(workspaceId) != .orderedSame { return nil }
        guard let full = fullId(ex, in: shortIds), let short = shortIds[full] else { return nil }
        let new = DeepLink(workspaceId: workspaceId, exerciseId: short, redo: link.redo).absoluteString
        return new == raw ? nil : new
    }

    /// 链接里写的 id（完整或前缀，不分大小写）→ 本工作区里那道题的完整 id；认不出或对上好几道 → nil。
    static func fullId(_ written: String, in shortIds: [String: String]) -> String? {
        let key = written.uppercased()
        if shortIds[key] != nil { return key }
        guard key.count >= 8 else { return nil }
        let hits = shortIds.keys.filter { $0.hasPrefix(key) }
        return hits.count == 1 ? hits[0] : nil
    }
}
