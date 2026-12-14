import Foundation

/// 知识关联（`KNOWLEDGE-LINKS-PLAN.md`，用户 2026-11-12「让一个学科的知识串起来」）：Markdown 笔记、PDF 的页、批注之间的引用。
///
/// 🔴 **关系只从文字里认，不另存一张关系表**（用户 2026-11-12 拍板）：
///  · 笔记 / 批注正文里的 `[[笔记名]]`、`[[书名]]`、`[[书名#page=12]]`（Obsidian 链 PDF 的写法）；
///  · 正文里的 `unireader://open?…`（批注右键「拷贝链接」贴进来的，能指到某页、某条批注；`&ex=` 指到一道习题）；
///  · 批注本来就挂在某本书的某一页上（结构关系，不用写）。
/// 不改数据库结构，平板 / 服务器不用跟着改；要加一条关系就是在笔记或批注里写一个链接（红线 9：App 自己不改正文）。
///
/// 只依赖 Foundation（+ `DeepLink` / `MarkdownLink` / `NoteIndex`，都是纯的），`Packages/UniReaderKit/Tests/UniCoreTests/KnowledgeLinksTests.swift` 直接编它。

/// 一个链接指到哪。页码 0 起。
public enum LinkTarget: Hashable {
    case note(NoteRef)
    /// `page` nil = 整本书。
    case document(id: String, page: Int?)
    /// `page` 只有链接里写了才有（「拷贝链接」拷批注时不带页）。
    case annotation(documentId: String, id: String, page: Int?)
    /// 一道习题（`unireader://open?…&ex=<exercise_id>`，练习页「拷贝链接」、Agent 写进笔记的那种；2026-12-12 起认）。
    /// 只当链出的终点：习题自己的正文不进关联（`KNOWLEDGE-LINKS-PLAN.md §1`）。
    case exercise(id: String)

    /// 书 / 书页 / 批注所在的那本书；笔记与习题没有（习题属于哪本书要查库，纯逻辑这层不知道）。
    public var documentID: String? {
        switch self {
        case .note, .exercise: return nil
        case .document(let d, _), .annotation(let d, _, _): return d
        }
    }
}

public enum KnowledgeLinks {

    /// 正文里的一处链接。
    public struct Occurrence: Equatable {
        public enum Kind: Equatable { case wiki, url }
        public var kind: Kind
        /// wiki = `[[ ]]` 里面那一串（含 `#…` 与 `|别名`）；url = 整条 `unireader://…`。
        public var target: String
        /// 原样写法（`[[极限|定义]]` / `[文字](unireader://…)` 里的那条链接）。
        public var raw: String
        /// 第几行（1 起）。
        public var line: Int
        /// 那一行的文字（去掉首尾空白，最长 160 字），给「关联」面板与 Agent 当上下文。
        public var context: String

        public init(kind: Kind, target: String, raw: String, line: Int, context: String) {
            self.kind = kind
            self.target = target
            self.raw = raw
            self.line = line
            self.context = context
        }
    }

    /// `unireader://` 链接（行内链接 `[文字](…)`、尖括号 `<…>`、光秃的都算）。
    static let urlRegex = try! NSRegularExpression(pattern: #"unireader://[^\s<>()\[\]"'`]+"#)

    /// 正文里的全部链接（按出现顺序）：`[[…]]`（图片嵌入不算）与 `unireader://…`。代码块 / 行内代码 / frontmatter 里的不算。
    public static func occurrences(in text: String) -> [Occurrence] {
        let ns = text as NSString
        guard ns.length > 0, text.contains("[[") || text.contains("unireader://") else { return [] }
        let guarded = MarkdownLink.protectedRanges(text)
        let lines = MarkdownScan.LineStarts(text)
        func lineIndex(_ loc: Int) -> Int { lines.index(at: loc) }
        func context(_ li: Int) -> String {
            let s = ns.substring(with: lines.range(ofLine: li)).trimmingCharacters(in: .whitespacesAndNewlines)
            return s.count > 160 ? String(s.prefix(160)) + "…" : s
        }
        var found: [(Int, Occurrence)] = []
        for m in MarkdownLink.wikiMatches(in: text) where !m.isImageEmbed && !m.parts.target.isEmpty {
            found.append((m.range.location, Occurrence(kind: .wiki, target: m.inner, raw: m.raw, line: m.line, context: context(m.line - 1))))
        }
        for m in urlRegex.matches(in: text, range: ns.fullRange)
        where !guarded.contains(where: { NSIntersectionRange($0, m.range).length > 0 }) {
            let url = ns.substring(with: m.range)
            let li = lineIndex(m.range.location)
            found.append((m.range.location, Occurrence(kind: .url, target: url, raw: url, line: li + 1, context: context(li))))
        }
        return found.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// 一处链接 → 指到哪。`noteKeys` = 工作区里全部笔记的 `NoteRef.key`（`unireader://…&md=` 给的可能是 key）；
    /// `rowIDs` = 内建笔记库行 UUID → note key（`&md=<uuid>` 那种）。认不出 = nil（断了，或者是别的工作区的）。
    public static func resolve(_ o: Occurrence, index: NoteIndex, noteKeys: Set<String>, rowIDs: [String: String] = [:]) -> LinkTarget? {
        switch o.kind {
        case .wiki:
            return index.target(for: o.target)
        case .url:
            guard let url = URL(string: o.target), let link = try? DeepLink.parse(url) else { return nil }
            if let md = link.markdownId {
                if noteKeys.contains(md), let r = NoteRef(key: md) { return .note(r) }
                if let k = rowIDs[md], let r = NoteRef(key: k) { return .note(r) }
                return index.note(for: md).map { .note($0) }
            }
            // 与 `DeepLinkRouter` 同一优先次序：md → ex → doc
            if let ex = link.exerciseId { return .exercise(id: ex) }
            guard let doc = link.documentId else { return nil }
            let page = link.page.map { $0 - 1 }
            if let n = link.noteId { return .annotation(documentId: doc, id: n.uuidString, page: page) }
            return .document(id: doc, page: page)
        }
    }

    /// `[[` 候选选中一本书 / 一页时写进正文的那段。书名里有 `[[ ]]` 认不了的字符（`[` `]` `|`）就写成 `unireader://` 链接，由调用方给。
    public static func wikiFragment(bookTitle: String, page: Int?) -> String? {
        guard !bookTitle.contains("["), !bookTitle.contains("]"), !bookTitle.contains("|"), !bookTitle.isEmpty else { return nil }
        return "[[" + bookTitle + (page.map { "#page=\($0 + 1)" } ?? "") + "]]"
    }
}
