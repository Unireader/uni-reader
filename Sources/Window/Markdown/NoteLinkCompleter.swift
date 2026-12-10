import AppKit
import MarkdownEngineNative
import UniCore
import UniStore

/// 输入 `[[` 时的候选列表（`MARKDOWN-NOTES-PLAN.md §12`；2026-11-12 扩到书 / 书页 / 批注 / 笔记段落，`KNOWLEDGE-LINKS-PLAN.md §3`）。
/// 整页笔记、笔记小窗、批注编辑框、图片笔记说明框都用它。
///
/// 候选三层，按这个顺序排：
///  ① 名字对得上的：笔记、书（`[[书名]]`），以及**同一工作区开着的 PDF 正在看的那一页**（`[[书名#page=N]]`，边看书边记笔记最常用）；
///     打了 `书名#12` / `书名#page=12` 就给那本书的第 12 页；
///  ② 按正文搜出来的（两个字起，走全工作区搜索索引 `SearchIndex`，停手 0.15 秒再查）：书里的某页 → `[[书名#page=N]]`、
///     批注 → `[引文](unireader://…&note=…)`（批注没有名字，用 Markdown 链接，文字取它的前几个字）、笔记里的某一段 → `[[笔记名#标题]]`。
///
/// 接在 Markdown 引擎包的编辑区（`MarkdownEditorView`）上（`attach(to:)`）：宿主在编辑区的 `onTextChange` / `onSelectionChange`
/// 里转调 `textChanged()` / `selectionChanged()`，这里按光标前的源码认出「正在打一条 `[[…]]`」（`typing()`）；
/// 列表开着时 ↑↓ / 回车 / Esc 由编辑区的 `keyInterceptor` 先交给这里；选中后用 `editor.replace` 把那一段换掉（一步撤销）。这里做三件事：
/// 按已经打的字从工作区的笔记里挑候选、摆出列表（与 Agent 输入框 `@` 的候选是同一块 `AgentMentionPopup`：
/// 不抢焦点的子窗口，系统菜单材质）、选中后把整条换成 `[[笔记名]]`。
///
/// 🔴 写回去的只有**用户此刻正在打的那一条**（红线 9：自动维护不改正文；这是用户自己的编辑）。写的是名字、不带 `|id`
/// （按名字解析，见 `WorkspaceWikiIndex`）。
///
/// 2026-12-02 引擎换成 markdown-engine-native：原来那套引擎回调（`onInlineSelectionChange` / `pendingInlineReplacement`…）没有了，
/// 「光标在不在一条 `[[…]]` 里」改由这里按源码认。
@MainActor
final class NoteLinkCompleter {
    /// 光标正在一条刚打的 `[[…]]` 里。
    struct Typing: Equatable {
        /// 从 `[[` 起到光标；光标后面紧跟着 `]]`（引擎自动配对补上的）也算进来。选中候选后整段换掉。
        var range: NSRange
        /// 这段源码（如 `[[极限]]`）。
        var placeholder: String
        /// `[[` 到光标这一段在屏幕上的矩形（列表贴着它弹）。
        var anchor: NSRect
    }

    private weak var workspace: WorkspaceManager?
    /// 正在编辑的这一篇的 `NoteRef.key`（候选里不列自己）。改名后由 `MarkdownDocView.noteMoved` 换成新的。
    var ownKey: String
    /// 接着的编辑区（选中候选后由它写回去）。
    private(set) weak var editor: MarkdownEditorView?

    private let popup = AgentMentionPopup()
    private var selection: Typing?
    /// 在哪一条 `[[…]]` 上按过 Esc（记它 `[[` 的位置）：还在这一条里就不再弹，换了一条（另起的 `[[`）照常弹。
    /// 原来是个开关、只在「光标离开」时清掉：一次插进一整段（粘贴）另起一条 `[[` 时中间没离开过，新那条也弹不出来
    /// （2026-12-10 自测 `linkComplete` 查出）。
    private var dismissedAt: Int?
    /// 候选只在一次弹出期间取一遍（不是每敲一个字扫一遍工作区）。
    private var candidates: [AgentMention]?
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
        popup.onPick = { [weak self] in self?.pick($0) }
    }

    /// 接上编辑区：它的按键先给这里看一眼（列表开着时 ↑↓ / 回车 / Esc 归列表）。
    func attach(to editor: MarkdownEditorView) {
        self.editor = editor
        editor.keyInterceptor = { [weak self] event in self?.intercept(event) ?? false }
    }

    /// 宿主转调：正文改了（打字、粘贴…）。只在**打字**时才认进入，点进一条现成的链接不弹。
    func textChanged() { update(typed: true) }

    /// 宿主转调：选区变了（光标挪了）。已经在一条 `[[…]]` 里时跟着挪 / 退出。
    func selectionChanged() { update(typed: false) }

    private func update(typed: Bool) {
        guard typed || selection != nil else { return }
        state(typing())
    }

    /// 光标前面同一行里有没打完的 `[[`（中间没有 `]` `[` 换行；`![[` 是图片，不算）。
    private func typing() -> Typing? {
        guard let editor, editor.window != nil, !editor.hasMarkedText() else { return nil }
        let engine = editor.engine
        let sel = editor.selectedRange()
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
        let anchor = editor.screenRect(for: NSRange(location: start, length: caret - start))
        return Typing(range: range, placeholder: engine.substring(range).0, anchor: anchor)
    }

    /// 光标进了 / 出了（nil）一条正在打的 `[[…]]`，或它的位置变了。
    private func state(_ state: Typing?) {
        guard let state else {
            selection = nil
            dismissedAt = nil
            candidates = nil
            searchHits = []
            searchedQuery = ""
            searchTask?.cancel()
            popup.hide()
            return
        }
        selection = state
        refresh()
    }

    /// 列表开着时的 ↑ ↓ / 回车 / Esc（输入法组字时、带修饰键时不管）。返回 true = 这一下归列表。
    private func intercept(_ e: NSEvent) -> Bool {
        guard popup.isShown, selection != nil, editor?.hasMarkedText() == false,
              e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
        switch e.keyCode {
        case 126: popup.move(-1)
        case 125: popup.move(1)
        case 36, 76:
            guard let m = popup.selectedItem else { return false }
            pick(m)
        case 53:
            dismissedAt = selection?.range.location
            popup.hide()
        default:
            return false
        }
        return true
    }

    /// 编辑区要拆了 / 切走了。
    func close() {
        selection = nil
        popup.hide()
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

    private func refresh() {
        guard let selection, dismissedAt != selection.range.location, let ws = workspace, let window = editor?.window else { popup.hide(); return }
        if candidates == nil { candidates = buildCandidates(ws) }
        let q = Self.query(from: selection.placeholder)
        var list = AgentMentionMatch.rank(candidates ?? [], query: q, limit: 30)
        list = pageCandidates(ws, placeholder: selection.placeholder) + list
        scheduleSearch(ws, query: q)
        let seen = Set(list.map(\.id))
        list += searchHits.filter { !seen.contains($0.id) }
        guard !list.isEmpty else { popup.hide(); return }
        popup.show(list, anchor: selection.anchor, parent: window, below: true)
    }

    private func pick(_ m: AgentMention) {
        guard let selection else { return }
        popup.hide()
        editor?.replace(selection.range, with: fragments[m.id] ?? Self.fragment(for: m.name))
    }

    // MARK: - 候选（`KNOWLEDGE-LINKS-PLAN.md §3`）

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
                self.refresh()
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

#if DEBUG
extension NoteLinkCompleter {
    /// 自测：候选列表开着时的位置（关着 = nil）。
    var selfTestPopupFrame: NSRect? { popup.selfTestFrame }
    /// 自测：正在打的那条 `[[…]]` 在屏幕上的矩形（列表贴着它弹）。
    var selfTestAnchor: NSRect? { selection?.anchor }
}
#endif
