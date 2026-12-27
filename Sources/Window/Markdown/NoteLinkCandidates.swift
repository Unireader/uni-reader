import Foundation
import MarkdownEngineNative
import UniCore
import UniStore

/// 输入 `[[` 时列哪些候选、选中后写什么（`KNOWLEDGE-LINKS-PLAN.md §3`）。Mac 与 iOS 共用；列表长什么样、按键归谁各端自己管
/// （Mac `NoteLinkCompleter`，iOS `NoteLinkList`）。
///
/// 候选按这个顺序排：书页（开着的书正在看的那一页；打了 `书名#12` 就是第 12 页）→ 名字对得上的笔记与书 → 按正文搜出来的
/// （要有搜索索引 `SearchService`；iOS 还没有，这一层就空着）。
@MainActor
final class NoteLinkCandidates {
    private weak var workspace: WorkspaceManager?
    /// 正在编辑的这一篇的 `NoteRef.key`（候选里不列自己）。
    var ownKey: String
    /// 按正文搜的结果回来了：再问一次 `list`。
    var onSearched: () -> Void = {}

    /// 名字层只在一次弹出期间取一遍（不是每敲一个字扫一遍工作区）。
    private var named: [AgentMention]?
    /// 候选 id → 选中后写进正文的那段（笔记以外的几种）。
    private var fragments: [String: String] = [:]
    /// 按正文搜到的候选（跟着已打的字变；查询在后台）。
    private var searchHits: [AgentMention] = []
    private var searchedQuery = ""
    private var searchTask: Task<Void, Never>?
    private var indexKicked = false

    init(workspace: WorkspaceManager, ownKey: String) {
        self.workspace = workspace
        self.ownKey = ownKey
    }

    /// 光标正在一条刚打的 `[[…]]` 里：同一行里前面有没打完的 `[[`（中间没有 `]` `[` 换行；`![[` 是图片，不算）。
    /// - Returns: `range` = 从 `[[` 起到光标，后面紧跟着的 `]]`（引擎自动配对补上的）也算进来，选中候选后整段换掉；
    ///   `head` = `[[` 到光标（列表贴着它弹）；`text` = 整段源码（如 `[[极限]]`）。
    static func typing(in engine: MDEngine) -> (range: NSRange, head: NSRange, text: String)? {
        let sel = engine.selectedRange
        guard sel.length == 0 else { return nil }
        let caret = sel.location
        let lo = max(0, caret - 200)
        let (before, actual) = engine.substring(NSRange(location: lo, length: caret - lo))
        let ns = before as NSString
        let open = ns.range(of: "[[", options: .backwards)
        guard open.location != NSNotFound else { return nil }
        let typed = ns.substring(from: open.location + 2)
        guard !typed.contains("]"), !typed.contains("["), !typed.contains("\n") else { return nil }
        let start = actual.location + open.location
        if start > 0, engine.substring(NSRange(location: start - 1, length: 1)).0 == "!" { return nil }
        var end = caret
        if engine.substring(NSRange(location: caret, length: 2)).0 == "]]" { end += 2 }
        let range = NSRange(location: start, length: end - start)
        return (range, NSRange(location: start, length: caret - start), engine.substring(range).0)
    }

    /// `placeholder` = 正在打的那一整条（`[[极限]]`）。
    func list(for placeholder: String) -> [AgentMention] {
        guard let ws = workspace else { return [] }
        if named == nil { named = buildCandidates(ws) }
        let q = Self.query(from: placeholder)
        var list = pageCandidates(ws, placeholder: placeholder) + AgentMentionMatch.rank(named ?? [], query: q, limit: 30)
        scheduleSearch(ws, query: q)
        let seen = Set(list.map(\.id))
        list += searchHits.filter { !seen.contains($0.id) }
        return list
    }

    /// 选中这一条之后写进正文的那一段。
    func text(for m: AgentMention) -> String { fragments[m.id] ?? Self.fragment(for: m.name) }

    /// 离开了这一条 `[[…]]`：下次弹出重新取。
    func reset() {
        named = nil
        searchHits = []
        searchedQuery = ""
        searchTask?.cancel()
    }

    /// `[[名字` 里已经打的那一段（竖线 / 井号后面的是别名与小节，不参与找笔记）。
    /// 编辑区给的占位文字是**整条**（`[[ab]]`，后面的括号是引擎自动配对补上的），先剥掉方括号。
    static func query(from placeholder: String) -> String {
        var q = placeholder
        if q.hasPrefix("[[") { q.removeFirst(2) }
        if q.hasSuffix("]]") { q.removeLast(2) }
        for sep in ["|", "#"] { if let i = q.range(of: sep) { q = String(q[..<i.lowerBound]) } }
        return q.trimmingCharacters(in: .whitespaces)
    }

    /// 选中一篇之后写进正文的那一段。
    static func fragment(for fileName: String) -> String {
        "[[" + MarkdownImport.dropExt(fileName) + "]]"
    }

    // MARK: - 候选

    /// 名字层：笔记（按最近打开排，引用源的笔记没有「上次打开」排在后面，不列自己）+ 书库里的书。
    private func buildCandidates(_ ws: WorkspaceManager) -> [AgentMention] {
        fragments = [:]
        let notes = ws.allNotes.filter { $0.ref.key != ownKey }
            .enumerated()
            .sorted {
                let a = $0.element.lastOpenedAt ?? .distantPast, b = $1.element.lastOpenedAt ?? .distantPast
                return a != b ? a > b : $0.offset < $1.offset
            }
            .compactMap { AgentMention.note($0.element, in: ws) }
        let books = ws.documents.sorted { $0.lastOpenedAt > $1.lastOpenedAt }.map { d -> AgentMention in
            let id = "book:" + d.id
            fragments[id] = KnowledgeLinks.wikiFragment(bookTitle: d.title, page: nil)
                ?? "[\(Self.linkText(d.title))](\(ws.deepLink(doc: d.id).absoluteString))"
            return AgentMention(kind: .pdf, id: id, name: d.title,
                                detail: d.group.isEmpty ? L("Whole book") : "\(L("Whole book")) · \(d.group)", uri: "", symbol: "book.closed")
        }
        return notes + books
    }

    /// 书页：同一工作区开着的 PDF 正在看的那一页（已打的字对得上书名才列）；打了 `书名#12` / `书名#page=12` 就给那一页。
    private func pageCandidates(_ ws: WorkspaceManager, placeholder: String) -> [AgentMention] {
        var inner = placeholder
        if inner.hasPrefix("[[") { inner.removeFirst(2) }
        if inner.hasSuffix("]]") { inner.removeLast(2) }
        let parts = inner.split(separator: "#", maxSplits: 1).map(String.init)
        let nameQ = parts.first?.trimmingCharacters(in: .whitespaces) ?? ""
        var out: [AgentMention] = []
        func add(_ d: LibDocument, page: Int, detail: String) {
            let id = "page:\(d.id):\(page)"
            guard !out.contains(where: { $0.id == id }) else { return }
            fragments[id] = KnowledgeLinks.wikiFragment(bookTitle: d.title, page: page)
                ?? "[\(Self.linkText(d.title)) p.\(page + 1)](\(ws.deepLink(doc: d.id, page: page + 1).absoluteString))"
            out.append(AgentMention(kind: .pdf, id: id, name: String(format: L("%@ · page %d"), d.title, page + 1),
                                    detail: detail, uri: "", symbol: "doc.text.magnifyingglass"))
        }
        func matches(_ title: String) -> Bool {
            nameQ.isEmpty || title.range(of: nameQ, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil
        }
        // 写了页码：那本书的那一页
        if parts.count == 2 {
            var a = parts[1].trimmingCharacters(in: .whitespaces).lowercased()
            if a.hasPrefix("page=") { a.removeFirst(5) }
            if let n = Int(a), n > 0 {
                for d in ws.documents where matches(d.title) && n <= max(d.pageCount, 1) {
                    add(d, page: n - 1, detail: L("Page in this book"))
                    if out.count >= 5 { break }
                }
                return out
            }
        }
        // 开着的书正在看的页（key 窗口的活动标签排最前）
        for t in ws.readers.tabs {
            guard let id = t.docID, let d = ws.document(id: id), matches(d.title) else { continue }
            add(d, page: t.session.currentPageIndex, detail: L("The page you are reading"))
        }
        return out
    }

    /// 正文层：按已打的字搜全工作区（书页、批注、笔记段落），停手 0.15 秒再查，结果回来再刷新列表。
    private func scheduleSearch(_ ws: WorkspaceManager, query q: String) {
        guard q.count >= 2 else {
            if !searchHits.isEmpty { searchHits = [] }
            searchedQuery = q
            return
        }
        guard q != searchedQuery else { return }
        searchedQuery = q
        searchTask?.cancel()
        guard let index = SearchService.index(for: ws, refreshInBackground: !indexKicked) else { return }
        indexKicked = true   // 这个补全框第一次搜时在后台对过一遍账了
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            let r = await index.keyword(q, filter: .init(kinds: ["pdf", "annotation", "markdown"]), limit: 12)
            await MainActor.run {
                guard let self, !Task.isCancelled, self.searchedQuery == q else { return }
                self.searchHits = r.hits.compactMap { self.mention(for: $0, ws: ws, terms: r.terms) }
                self.onSearched()
            }
        }
    }

    private func mention(for h: SearchIndex.Hit, ws: WorkspaceManager, terms: [String]) -> AgentMention? {
        let snippet = SearchText.snippet(h.body, terms: terms, radius: 24)
        switch h.kind {
        case "pdf":
            guard let d = ws.document(id: h.owner), let p = h.page else { return nil }
            let id = "page:\(d.id):\(p)"
            fragments[id] = KnowledgeLinks.wikiFragment(bookTitle: d.title, page: p)
                ?? "[\(Self.linkText(d.title)) p.\(p + 1)](\(ws.deepLink(doc: d.id, page: p + 1).absoluteString))"
            return AgentMention(kind: .pdf, id: id, name: String(format: L("%@ · page %d"), d.title, p + 1),
                                detail: snippet, uri: "", symbol: "doc.text.magnifyingglass")
        case "annotation":
            guard let d = ws.document(id: h.owner), let uuid = UUID(uuidString: h.sub) else { return nil }
            let id = "ann:" + h.sub
            let page = h.page.map { $0 + 1 }
            let text = Self.linkText(String(h.body.split(separator: "\n").first ?? "").trimmingCharacters(in: .whitespaces))
            let label = text.count > 24 ? String(text.prefix(24)) + "…" : (text.isEmpty ? L("Annotation") : text)
            fragments[id] = "[\(label)](\(ws.deepLink(doc: d.id, page: page, note: uuid).absoluteString))"
            let where_ = page.map { String(format: L("%@ · page %d"), d.title, $0) } ?? d.title
            return AgentMention(kind: .note, id: id, name: label, detail: where_, uri: "",
                                symbol: h.heading == "highlight" ? "highlighter" : (h.heading == "bookmark" ? "bookmark" : "note.text"))
        case "markdown":
            guard h.owner != ownKey, let ref = NoteRef(key: h.owner) else { return nil }
            let id = "sec:\(h.owner):\(h.line ?? 0)"
            let title = ref.title
            let heading = h.heading.trimmingCharacters(in: .whitespaces)
            let safeHeading = heading.isEmpty || heading.contains("[") || heading.contains("]") || heading.contains("|") || heading.contains("#")
            fragments[id] = safeHeading ? Self.fragment(for: title) : "[[\(title)#\(heading)]]"
            return AgentMention(kind: .note, id: id, name: safeHeading ? title : "\(title) › \(heading)", detail: snippet, uri: "",
                                symbol: "text.alignleft")
        default:
            return nil
        }
    }

    /// Markdown 链接文字里不能有方括号（会把链接截断）。
    private static func linkText(_ s: String) -> String {
        s.replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")").replacingOccurrences(of: "\n", with: " ")
    }
}
