import Foundation
import UniCore

/// ⌘P 快速打开里的一条（`QUICK-OPEN-PLAN.md`）：当前窗口工作区里的 PDF / Markdown 笔记 / 画板 / 网页 / 习题的一组，
/// 以及（2026-11-28 加的，§6）**单道题**和**目录项**、（2026-12-02 加的，§8）**正文命中**。
/// 回车打开 = 侧栏单击那一行 / 跳到那道题 / 跳到那一页（`QuickOpenController.open`）。
struct QuickOpenItem: Equatable {
    enum Target: Equatable {
        case document(String)
        case markdown(NoteRef)
        case board(UUID)
        /// 网页（`WEB-DOC-PLAN.md`）：同侧栏单击那一行。
        case web(String)
        case exercises(ExerciseScope)
        /// 一道题：在它那本书（不关联 PDF 的题 = 它那个分组）的题里停到这一道。
        case exercise(id: String, scope: ExerciseScope)
        /// 目录项：打开这篇、跳到这一页的这个位置。
        case toc(documentId: String, page: Int, frac: Double, label: String)
        /// 正文命中（PDF 一页）：打开这篇、跳到这一页，并把 `term` 填进查找（高亮那几处）。
        case page(documentId: String, page: Int, term: String)
        /// 正文命中（笔记一段）：打开这篇、停到第 `line` 行（1 起），并把 `term` 填进查找。
        case notePlace(NoteRef, line: Int, term: String)
        /// 正文命中（一条批注）：打开这篇、跳到它那一页。
        case annotation(documentId: String, page: Int, id: String)
    }

    var target: Target
    var kind: QuickOpenMatch.Kind
    /// 显示的名字：书名 / 笔记名 / 画板名 / 习题那一组的全称 / 题号 + 题干开头 / 目录项 / 命中在哪。
    var title: String
    /// 第二行（只显示）：哪一类 + 在哪 / 正文命中的前后文。
    var detail: String
    /// SF Symbols 名，同侧栏那一行。
    var symbol: String
    /// 拿来比的名字（nil = `title`）：章节那一级习题只比章节名，书名放进 `context`。
    var matchName: String? = nil
    /// 所在位置（只用来缩小范围，不含页码）：PDF 分组、笔记文件夹、书名 › 上级目录、书名 · 章节。
    var context: String = ""
    /// 只认「含」的长内容（题干全文、标签）。
    var keys: [String] = []
    /// 别的写法（题号带小节、题号别名「2.7」）。
    var aliases: [String] = []
    /// 名字认不认拼音（书 / 笔记 / 画板 / 习题组；题和目录项数量大，不算）。
    var pinyin: Bool = false
    /// 名字允许模糊命中。
    var fuzzy: Bool = true
    /// 至少要中在自己的字上（目录项、单道题、章节那一级习题），书名只用来缩小范围。
    var needsOwnHit: Bool = false

    static func == (a: QuickOpenItem, b: QuickOpenItem) -> Bool { a.target == b.target }

    var fields: QuickOpenMatch.Fields {
        QuickOpenMatch.Fields(kind: kind, name: matchName ?? title, context: context, keys: keys, aliases: aliases, pinyin: pinyin,
                              fuzzy: fuzzy, needsOwnHit: needsOwnHit)
    }

    /// 一道题的一行：题号（带小节）+ 题干开头。章节进 `context`（「基础2.7」的「基础」中在章节上），题号别名进 `aliases`。
    static func exercise(_ e: Exercise, bookTitle: String, scope: ExerciseScope) -> QuickOpenItem {
        let num = e.number.trimmingCharacters(in: .whitespaces)
        let sec = e.section.trimmingCharacters(in: .whitespaces)
        let label = [sec, num].filter { !$0.isEmpty }.joined(separator: " ")
        let stem = oneLine(e.payload.stem)
        let title = label.isEmpty ? String(stem.prefix(60)) : label + "  " + String(stem.prefix(50))
        var place = [L("Exercise"), bookTitle]
        if !e.chapterInGroup.isEmpty { place.append(e.chapterInGroup.joined(separator: " / ")) }
        if let p = e.page { place.append(String(format: L("Page %d"), p + 1)) }
        var keys = [String(stem.prefix(400))]
        keys += e.tags
        if let t = e.payload.passage?.title { keys.append(t) }
        return QuickOpenItem(target: .exercise(id: e.id, scope: scope), kind: .exercise, title: title,
                             detail: place.filter { !$0.isEmpty }.joined(separator: " · "),
                             symbol: "questionmark.square",
                             context: ([bookTitle] + e.chapter).joined(separator: " "),
                             keys: keys, aliases: [num + sec] + QuickOpenMatch.exerciseAliases(number: num, chapter: e.chapter),
                             fuzzy: false, needsOwnHit: true)
    }

    /// 目录树拍平成行：名字 = 目录项，第二行 = 目录 · 书名 › 上级 · 第几页（页码只显示、不参与比）。坏书签（没有页）跳过。
    static func tocItems(_ entries: [TOCEntry], documentId: String, bookTitle: String) -> [QuickOpenItem] {
        var out: [QuickOpenItem] = []
        func walk(_ list: [TOCEntry], _ path: [String]) {
            for e in list {
                let label = oneLine(e.label)
                if let p = e.pageIndex, !label.isEmpty {
                    let place = ([bookTitle] + path).joined(separator: " › ")
                    out.append(QuickOpenItem(target: .toc(documentId: documentId, page: p, frac: e.frac, label: label),
                                             kind: .toc, title: label,
                                             detail: place + " · " + String(format: L("Page %d"), p + 1),
                                             symbol: "list.bullet",
                                             context: ([bookTitle] + path).joined(separator: " "),
                                             fuzzy: false, needsOwnHit: true))
                }
                walk(e.children, path + (label.isEmpty ? [] : [label]))
            }
        }
        walk(entries, [])
        return out
    }

    /// 目录项、单道题的原料（`heavyInput` 在主线程取，`heavyItems` 可在后台建）。相等 = 建出来的条目也一样，可以复用上次的。
    struct HeavyInput: Equatable {
        struct TOC: Equatable {
            var documentId: String
            var bookTitle: String
            var entries: [TOCEntry]
            static func == (a: TOC, b: TOC) -> Bool {
                a.documentId == b.documentId && a.bookTitle == b.bookTitle && Self.same(a.entries, b.entries)
            }
            /// 目录树比内容（`TOCEntry.id` 每次解析都是新的，不算）。
            private static func same(_ a: [TOCEntry], _ b: [TOCEntry]) -> Bool {
                a.count == b.count && zip(a, b).allSatisfy {
                    $0.label == $1.label && $0.pageIndex == $1.pageIndex && $0.frac == $1.frac && same($0.children, $1.children)
                }
            }
        }
        struct Question: Equatable {
            var exercise: Exercise
            var bookTitle: String
            var scope: ExerciseScope
        }
        var tocs: [TOC] = []
        var exercises: [Question] = []
    }

    /// 目录项（按书库顺序）在前、单道题在后。不碰 App 状态，可在后台跑。
    static func heavyItems(_ input: HeavyInput) -> [QuickOpenItem] {
        var out: [QuickOpenItem] = []
        for t in input.tocs { out += tocItems(t.entries, documentId: t.documentId, bookTitle: t.bookTitle) }
        for q in input.exercises { out.append(exercise(q.exercise, bookTitle: q.bookTitle, scope: q.scope)) }
        return out
    }

    /// 压成一行（换行、连续空白 → 一个空格）。
    static func oneLine(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
    }
}

@MainActor
extension QuickOpenItem {
    /// 这个工作区里能打开的文件和习题组：PDF、笔记、画板按「上次打开」混排（没打开过的排后面），
    /// 习题各组跟在后面、按侧栏的先后（全部 / 错题本 / 收藏 / 每本书 → 章节）。
    /// 目录项和单道题（数量大，只在输入后或选了目录 / 习题范围时出现）不在这里：主线程上 `heavyInput` 取原料，
    /// 后台 `heavyItems` 建条目（2026-12-04：每次弹出都在主线程建几千条，采样里一次 ⌘P 卡半秒以上）。
    static func all(in ws: WorkspaceManager) -> [QuickOpenItem] {
        var recent: [(Date, QuickOpenItem)] = []
        for d in ws.documents {
            let detail = d.group.isEmpty ? "PDF" : "PDF · " + d.group
            recent.append((d.lastOpenedAt, QuickOpenItem(target: .document(d.id), kind: .pdf, title: d.title, detail: detail,
                                                         symbol: "doc.richtext", context: d.group, pinyin: true)))
        }
        for n in ws.allNotes {
            let src = ws.noteSource(id: n.ref.sourceID)?.name ?? ""
            let place = [src, n.ref.folder].filter { !$0.isEmpty }.joined(separator: " / ")
            let detail = place.isEmpty ? L("Markdown Note") : L("Markdown Note") + " · " + place
            recent.append((n.lastOpenedAt ?? .distantPast,
                           QuickOpenItem(target: .markdown(n.ref), kind: .markdown, title: n.title, detail: detail,
                                         symbol: "text.document", context: n.ref.folder, pinyin: true)))
        }
        for b in ws.boards {
            recent.append((b.lastOpenedAt ?? .distantPast,
                           QuickOpenItem(target: .board(b.id), kind: .board, title: b.displayName, detail: L("Board"),
                                         symbol: "scribble.variable", pinyin: true)))
        }
        for w in ws.webDocs {
            let title = w.title.isEmpty ? L("Web Page") : w.title
            let detail = w.groupName.isEmpty ? L("Web Page") : L("Web Page") + " · " + w.groupName
            recent.append((w.lastOpenedAt ?? .distantPast,
                           QuickOpenItem(target: .web(w.id), kind: .web, title: title, detail: detail,
                                         symbol: "globe", context: w.groupName, pinyin: true)))
        }
        // 稳定排序：同一时间（多为「没打开过」）保持原来的先后
        var out = recent.enumerated()
            .sorted { $0.element.0 != $1.element.0 ? $0.element.0 > $1.element.0 : $0.offset < $1.offset }
            .map(\.element.1)
        for g in ExerciseGroupNode.flatten(ws.exerciseGroups()) {
            var item = QuickOpenItem(target: .exercises(g.scope), kind: .exerciseGroup, title: ws.exerciseScopeTitle(g.scope),
                                     detail: L("Exercises") + " · " + String(format: L("%d questions"), g.count),
                                     symbol: g.scope.symbolName, pinyin: true)
            // 章节那一级：只比章节名，书名（错题本 · 书名 …）只用来缩小范围——单打书名不把每一章都列出来
            // （全部那份清单底下的分组行标题就是分组名，照常比标题）
            if case .chapter(let id, let path) = g.scope.place, !path.isEmpty,
               g.scope.list != .all || id != ExerciseScope.looseId {
                item.matchName = path.last
                item.context = ws.exerciseScopeTitle(g.scope.at(.document(id))) + " " + path.dropLast().joined(separator: " ")
                item.needsOwnHit = true
            }
            out.append(item)
        }
        return out
    }

    /// 目录项、单道题的原料（只取数，不建条目）：目录按书库顺序（`toc`：每篇文档当前能拿到的目录）；
    /// 题 = 每本书的题（`exercises(in: .document)` 有按库版本的缓存）+ 不关联 PDF 的题（按分组）。
    static func heavyInput(in ws: WorkspaceManager, toc: [String: [TOCEntry]]) -> HeavyInput {
        var input = HeavyInput()
        for d in ws.documents {
            if let t = toc[d.id], !t.isEmpty { input.tocs.append(.init(documentId: d.id, bookTitle: d.title, entries: t)) }
        }
        for d in ws.documents {
            let scope = ExerciseScope.document(d.id)
            for e in ws.exercises(in: scope) { input.exercises.append(.init(exercise: e, bookTitle: d.title, scope: scope)) }
        }
        for e in ws.exercises(in: .document(ExerciseScope.looseId)) {
            let scope = ExerciseScope.chapter(ExerciseScope.looseId, e.group.map { [$0] } ?? [])
            input.exercises.append(.init(exercise: e, bookTitle: e.group ?? L("Ungrouped Exercises"), scope: scope))
        }
        return input
    }

    /// 正文命中（搜索索引 `SearchIndex.keyword` 的结果）→ 一行；书 / 笔记已经不在的跳过。
    /// `term` = 打开后填进查找框的那个词（输入里最长的一段）。
    /// `marks` = 摘要里括住命中那个词的记号。
    static func content(_ h: SearchIndex.Hit, in ws: WorkspaceManager, terms: [String], term: String,
                        marks: (open: String, close: String) = ("[", "]")) -> QuickOpenItem? {
        let snippet = oneLine(SearchText.snippet(h.body, terms: terms, radius: 40, marks: marks))
        switch h.kind {
        case "pdf":
            guard let d = ws.document(id: h.owner), let p = h.page else { return nil }
            return QuickOpenItem(target: .page(documentId: d.id, page: p, term: term), kind: .content,
                                 title: String(format: L("%@ · page %d"), d.title, p + 1), detail: snippet,
                                 symbol: "doc.text.magnifyingglass")
        case "markdown":
            guard let ref = NoteRef(key: h.owner), let url = ws.noteURL(ref),
                  FileManager.default.fileExists(atPath: url.path) else { return nil }
            let heading = oneLine(h.heading)
            return QuickOpenItem(target: .notePlace(ref, line: h.line ?? 1, term: term), kind: .content,
                                 title: heading.isEmpty ? ref.title : ref.title + " › " + heading, detail: snippet,
                                 symbol: "text.magnifyingglass")
        case "annotation":
            guard let d = ws.document(id: h.owner), let p = h.page else { return nil }
            let first = oneLine(String(h.body.split(separator: "\n").first ?? ""))
            let label = first.isEmpty ? L("Annotation") : String(first.prefix(40))
            let symbol = h.heading == "highlight" ? "highlighter" : (h.heading == "bookmark" ? "bookmark" : "note.text")
            return QuickOpenItem(target: .annotation(documentId: d.id, page: p, id: h.sub), kind: .content,
                                 title: label, detail: String(format: L("%@ · page %d"), d.title, p + 1), symbol: symbol)
        default:
            return nil
        }
    }
}
