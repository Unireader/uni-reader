import AppKit
import Combine
import UniCore
import UniStore

/// Inspector「关联」页（`KNOWLEDGE-LINKS-PLAN.md §5`；清理方案 T18 / WC C3 从 InspectorViewController 拆出）。
extension InspectorViewController {
    // MARK: 关联页（`KNOWLEDGE-LINKS-PLAN.md §5`）


    /// 正在看什么：一篇笔记（链出用编辑器里的实时正文），或某本书的某一页（链出用这一页批注的实时正文）。
    private func linksSignature() -> String? {
        if let ref = tabs.tab.noteRef {
            let text = MarkdownDocView.editors(showing: ref, in: workspace).first?.currentText ?? ""
            return "md|\(ref.key)|\(text.hashValue)"
        }
        guard let d = documentId else { return nil }
        let p = session.currentPageIndex
        // 整本书的批注都算（关联页也列别的页上批注链出去的）
        var h = Hasher()
        for n in session.textNotes { h.combine(n.id); h.combine(n.page); h.combine(n.text) }
        for n in session.imageNotes { h.combine(n.id); h.combine(n.page); h.combine(n.caption) }
        return "pdf|\(d)|\(p)|\(h.finalize())"
    }

    func refreshLinks() {
        guard let sig = linksSignature() else {
            guard lastSignature != "links|none" else { return }
            lastSignature = "links|none"
            linksShown = 0
            rebuild([hint(L("Open a document or a Markdown note to see its links."))])
            return
        }
        guard "links|" + sig != lastSignature else { return }
        lastSignature = "links|" + sig
        linksToken += 1
        let token = linksToken
        Task { [weak self] in
            // 翻页、打字时停手 0.25 秒再取，别每一下都对一遍索引
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard let self, token == self.linksToken else { return }
            let all = await KnowledgeGraph.load(self.workspace, wait: 3)
            guard token == self.linksToken, self.tab == .links else { return }
            let (views, content) = self.linksRows(all)
            guard content != self.linksShown || self.listStack.arrangedSubviews.isEmpty else { return }
            self.linksShown = content
            self.rebuild(views)
        }
    }

    /// 笔记 / 书页改过、别处存了笔记：关联页按签名重取（签名本身不含别处的改动，清掉它强制重取）。
    func linksMayHaveChanged() {
        guard tab == .links else { return }
        lastSignature = ""
        queueRefresh()
    }

    /// 返回行与「内容指纹」（指纹一样 = 显示的东西没变）。
    private func linksRows(_ all: [KnowledgeGraph.Link]) -> ([NSView], Int) {
        let ctx = KnowledgeGraph.context(workspace)
        var views: [NSView] = []
        var h = Hasher()
        var progress: [String: ExerciseProgress] = [:]   // 习题做没做、对不对：每组链接查一次库，不按行查
        func section(_ title: String, _ links: [KnowledgeGraph.Link], outgoing: Bool, showPage: Bool = false) {
            guard !links.isEmpty else { return }
            h.combine(title)
            views.append(sectionTitle("\(title) · \(links.count)"))
            progress.merge(workspace.exerciseProgress(ids: links.compactMap { if case .exercise(let id)? = outgoing ? $0.to : $0.from { return id }; return nil }),
                           uniquingKeysWith: { a, _ in a })
            for l in links {
                h.combine(l)
                // 习题做没做、对不对也算内容（做完一道题，签名没变、这里变了才重建）
                if case .exercise(let id)? = outgoing ? l.to : l.from { h.combine(progress[id]) }
                views.append(linkCard(l, outgoing: outgoing, showPage: showPage, progress: progress))
            }
        }
        if let ref = tabs.tab.noteRef {
            h.combine(ref)
            views.append(label(String(format: L("Links of “%@”"), ref.title), .headline))
            let text = MarkdownDocView.editors(showing: ref, in: workspace).first?.currentText ?? workspace.noteBody(ref) ?? ""
            section(L("Links in this note"), KnowledgeGraph.outgoing(text: text, from: .note(ref), ctx), outgoing: true)
            section(L("Backlinks"), KnowledgeGraph.backlinks(all, note: ref), outgoing: false)
        } else if let d = documentId {
            let s = session, p = s.currentPageIndex
            h.combine(d); h.combine(p)
            views.append(label(String(format: L("Links on page %d"), p + 1), .headline))
            // 这本书全部批注链出去的（实时）；这一页的单列一组，其余页的另一组（停在别的页也看得到，用户 2026-11-12 报）
            var out: [KnowledgeGraph.Link] = []
            for n in s.textNotes {
                out += KnowledgeGraph.outgoing(text: n.text, from: .annotation(documentId: d, id: n.id.uuidString, page: n.page), line: 1, ctx)
            }
            for n in s.imageNotes {
                out += KnowledgeGraph.outgoing(text: n.caption, from: .annotation(documentId: d, id: n.id.uuidString, page: n.page), line: 1, ctx)
            }
            func onPage(_ l: KnowledgeGraph.Link) -> Bool { if case .annotation(_, _, p) = l.from { return true }; return false }
            var ids = Set(s.textNotes.filter { $0.page == p }.map { $0.id.uuidString })
            ids.formUnion(s.highlights.filter { $0.page == p }.map { $0.id.uuidString })
            ids.formUnion(s.imageNotes.filter { $0.page == p }.map { $0.id.uuidString })
            ids.formUnion(s.bookmarks.filter { $0.page == p }.map { $0.id.uuidString })
            section(L("Linked from annotations on this page"), out.filter(onPage), outgoing: true)
            let toThisPage = KnowledgeGraph.toPage(all, documentId: d, page: p, annotationIDs: ids)
                .filter { if case .annotation(d, _, p) = $0.from { return false }; return true }
            section(L("Links to this page"), toThisPage, outgoing: false)
            // 链到这本书（整本、别的页、别的批注）的，本书自己批注里的不算（那些在「其他页的批注链到」里）
            let here = Set(toThisPage)
            let toBook = all.filter { $0.to?.documentID == d && !here.contains($0) && $0.from.documentID != d }
            section(L("Links to this book"), toBook, outgoing: false, showPage: true)
            section(L("Linked from annotations on other pages"), out.filter { !onPage($0) }, outgoing: true, showPage: true)
        }
        if views.count <= 1 {
            views.append(hint(L("Nothing is linked here yet. In a note or an annotation, type [[ to link a note, a book page or an annotation.")))
        }
        return (views, h.finalize())
    }

    /// 一行：链出的显示「指到哪」，被引用的显示「从哪来」；点了打开它。第二行是链接所在那一行的文字。
    /// `showPage` = 第二行前面注明「哪一页」：链出的注明批注在第几页，被引用的注明链到第几页（整本书的不注）。
    private func linkCard(_ l: KnowledgeGraph.Link, outgoing: Bool, showPage: Bool = false,
                          progress: [String: ExerciseProgress] = [:]) -> NSView {
        let shown = outgoing ? l.to : l.from
        let (symbol, title) = shown.flatMap(describe) ?? ("link.badge.plus", String(format: L("Not found: %@"), l.raw))
        // 习题：图标换成做没做、对不对（2026-12-12 用户要；题不在了走上面的「找不到」）
        let mark: (symbol: String, tint: NSColor?, text: String)? = {
            guard case .exercise(let id)? = shown, let p = progress[id] else { return nil }
            return ExerciseLinkMarks.mark(p)
        }()
        var detail = l.context
        if showPage {
            let pg: Int?
            switch outgoing ? l.from : (l.to ?? l.from) {
            case .annotation(_, let a, let p): pg = p ?? annotationPage(a)
            case .document(_, let p): pg = p
            case .note, .exercise: pg = nil
            }
            if let pg { detail = String(format: L("Page %d"), pg + 1) + " · " + detail }
        }
        if !outgoing, case .note = l.from, let line = l.line { detail = String(format: L("Line %d"), line) + " · " + detail }
        let sub = multiline(detail, .caption1, lines: 2)
        sub.textColor = .labelColor
        let head = mark.map { symbolLabel($0.symbol, title, tint: $0.tint, help: $0.text) } ?? symbolLabel(symbol, title)
        let card = InspectorCard(content: vstack([head, sub], spacing: 2), buttons: [])
        if let shown { card.onTap = { [weak self] in
            guard let self else { return }
            if case .note(let ref) = shown { self.tabs.openMarkdown(ref) } else { DeepLinkRouter.open(shown, in: self.workspace) }
        } }
        return card
    }

    /// nil = 指到的东西不在了（目前只有习题查得出：题被删了），按断链显示。
    private func describe(_ t: LinkTarget) -> (String, String)? {
        switch t {
        case .note(let ref):
            return ("doc.text", workspace.note(ref: ref)?.title ?? ref.title)
        case .document(let d, let p):
            let title = workspace.document(id: d)?.title ?? d
            return ("book.closed", p.map { String(format: L("%@ · page %d"), title, $0 + 1) } ?? title)
        case .annotation(let d, let a, let p):
            let title = workspace.document(id: d)?.title ?? d
            var page = p
            if page == nil, d == documentId { page = annotationPage(a) }
            return ("note.text", L("Annotation") + " · " + (page.map { String(format: L("%@ · page %d"), title, $0 + 1) } ?? title))
        case .exercise(let id):
            guard let e = workspace.exercise(id: id) else { return nil }
            // 题号 + 题干开头（链接里的文字常常只有题号，光看它认不出是哪道），再是书名（不关联 PDF 的写分组名）· 第几页
            var parts = [e.label + "  " + e.stemPreview(24)]
            parts.append(e.documentId.flatMap { workspace.document(id: $0)?.title } ?? e.group ?? L("Exercises"))
            if let p = e.pageLabel { parts.append(p) }
            return ("questionmark.square", L("Exercise") + " · " + parts.joined(separator: " · "))
        }
    }

    private func annotationPage(_ id: String) -> Int? {
        let s = session
        if let n = s.textNotes.first(where: { $0.id.uuidString == id }) { return n.page }
        if let h = s.highlights.first(where: { $0.id.uuidString == id }) { return h.page }
        if let n = s.imageNotes.first(where: { $0.id.uuidString == id }) { return n.page }
        return s.bookmarks.first(where: { $0.id.uuidString == id })?.page
    }
}
