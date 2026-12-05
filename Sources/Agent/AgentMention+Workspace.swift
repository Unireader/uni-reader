import Foundation
import UniCore
import UniStore

/// 由工作区里的东西造 `AgentMention`（`ACP-AGENT-PLAN.md §8`、§11）：输入框 `@` 的候选（PDF / 笔记）与
/// 侧栏「在 Agent 中引用」（侧栏每一种条目）都走这里，同一样东西两条路进来给 Agent 的是同一份说明；
/// 习题标签里引用某一道题也是（§15）。
///
/// 🔴 只给名字、位置和「用哪个 MCP 工具读」，不给内容（同 §8）。
@MainActor
extension AgentMention {

    /// 一篇 PDF：名字是书名 + .pdf（`pdfName`），位置是 file URL（没有文件时退成 `unireader://`）。
    /// 第二行只在用的是工作区外的原文件、且文件名和名字不一样时写那个文件名
    /// （工作区里那份叫 `PDFs/<UUID>.pdf` / `<内容哈希>.pdf`，写出来只是一串编号）。
    static func pdf(_ d: LibDocument, in ws: WorkspaceManager) -> AgentMention {
        let path = ws.currentFilePath(documentId: d.id)
        var uri: String
        if let path {
            uri = URL(fileURLWithPath: path).absoluteString
        } else {
            var link = workspaceLink(ws)
            link.documentId = d.id
            uri = link.absoluteString
        }
        let name = pdfName(title: d.title)
        var detail = ""
        if let path {
            let file = (path as NSString).lastPathComponent
            let inside = ws.folder.map { path.hasPrefix($0.standardizedFileURL.path + "/") } ?? false
            if !inside, file != name { detail = file }
        }
        return AgentMention(kind: .pdf, id: d.id, name: name, detail: detail, uri: uri)
    }

    /// 输入框 `@` 的目录候选：每个笔记源本身 + 它底下各级子目录（侧栏「在 Agent 中引用」目录给的是同一份，§11）。
    /// 哪些源同侧栏：有笔记的源，或引用目录（空的也列）。顺序 = 侧栏上的顺序（源 → 目录树先序）。
    static func noteFolders(in ws: WorkspaceManager) -> [AgentMention] {
        var out: [AgentMention] = []
        func walk(_ source: NoteRoot, _ f: NoteFolder) {
            for sub in f.folders {
                out.append(.folder(source: source, path: sub.path, in: ws))
                walk(source, sub)
            }
        }
        for section in ws.noteTrees where section.root.hasAnything || section.source.kind == .reference {
            out.append(.folder(source: section.source, path: "", in: ws))
            walk(section.source, section.root)
        }
        return out
    }

    /// 一篇 Markdown 笔记（文件在哪都不知道 → nil）。
    static func note(_ n: NoteItem, in ws: WorkspaceManager) -> AgentMention? {
        guard let url = ws.noteURL(n.ref) else { return nil }
        let src = ws.noteSource(id: n.ref.sourceID)?.name ?? ""
        let place = [src, n.ref.folder].filter { !$0.isEmpty }.joined(separator: " / ")
        return AgentMention(kind: .note, id: n.ref.key, name: url.lastPathComponent, detail: place, uri: url.absoluteString)
    }

    /// 笔记源里的一个目录；`path` 为空 = 整个源（侧栏段头）。
    static func folder(source: NoteRoot, path: String, in ws: WorkspaceManager) -> AgentMention {
        let name = path.isEmpty ? source.name : (path as NSString).lastPathComponent
        let url = ws.noteRootURL(source).map { path.isEmpty ? $0 : $0.appendingPathComponent(path) }
        let place = path.isEmpty ? "the top of the note source" : "folder \"\(path)\""
        let list = path.isEmpty ? "list_markdown_notes (source \"\(source.name)\")"
                                : "list_markdown_notes (source \"\(source.name)\", folder \"\(path)\")"
        return AgentMention(
            kind: .folder, id: source.id + "\u{1}" + path, name: name + "/",
            detail: path.isEmpty ? source.name : source.name + " / " + path,
            uri: url?.absoluteString ?? workspaceLink(ws).absoluteString,
            info: "A folder of Markdown notes in the UniReader workspace: note source \"\(source.name)\", \(place), "
                + "including its subfolders. List its notes with \(list) and read them with read_markdown.")
    }

    /// 一组 PDF（侧栏书库的段头：整个书库 / 未分组 / 某个分组）。`what` 是给 Agent 的那半句（它是哪一组）。
    static func documents(_ docs: [LibDocument], key: String, title: String, what: String,
                          in ws: WorkspaceManager) -> AgentMention {
        let shown = docs.prefix(40).map { "\"\($0.title)\" (document_id \($0.id))" }
        var list = shown.joined(separator: "; ")
        if docs.count > shown.count { list += "; and \(docs.count - shown.count) more (list_documents)" }
        return AgentMention(
            kind: .documents, id: key, name: title, detail: "", uri: workspaceLink(ws).absoluteString,
            info: "\(what) in the UniReader library, \(docs.count) PDF(s)" + (docs.isEmpty ? "." : ": \(list).")
                + " Read them through the unireader MCP tools.")
    }

    /// 一张画板。MCP 还没有读画板的工具，只给名字。
    static func board(_ b: BoardNote, in ws: WorkspaceManager) -> AgentMention {
        AgentMention(
            kind: .board, id: b.id.uuidString, name: b.displayName, detail: "", uri: workspaceLink(ws).absoluteString,
            info: "A board (a handwriting canvas) named \"\(b.displayName)\" in the UniReader workspace (board id \(b.id.uuidString)). "
                + "Its handwriting can't be read through the unireader MCP tools yet — only its name is known; "
                + "ask the user if you need what is on it.")
    }

    /// 全部画板（侧栏「画板」段头）。
    static func boards(_ bs: [BoardNote], title: String, in ws: WorkspaceManager) -> AgentMention {
        let names = bs.map { "\"\($0.displayName)\"" }.joined(separator: ", ")
        return AgentMention(
            kind: .boards, id: "boards", name: title, detail: "", uri: workspaceLink(ws).absoluteString,
            info: "All boards (handwriting canvases) in the UniReader workspace, \(bs.count)" + (bs.isEmpty ? "." : ": \(names).")
                + " Their handwriting can't be read through the unireader MCP tools yet — only their names are known.")
    }

    /// 习题的一组（侧栏「习题」那一段的任一行，或段头 = 全部）：名字用标签页标题那种全称（「高数 · 第一章」）。
    static func exercises(_ scope: ExerciseScope, count: Int?, in ws: WorkspaceManager) -> AgentMention {
        let title = ws.exerciseScopeTitle(scope)
        func book(_ id: String) -> String { "\"\(ws.document(id: id)?.title ?? id)\" (document_id \(id))" }
        func chapter(_ path: [String]) -> String {
            let json = (try? JSONSerialization.data(withJSONObject: path)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
            return path.isEmpty ? "the questions with no chapter (chapter [])" : "chapter \(json) and its sub-sections"
        }
        func args(_ id: String?, _ path: [String]?, _ filter: String?) -> String {
            var a: [String] = []
            if let id { a.append("document_id \(id)") } else { a.append("all_documents true") }
            if let path {
                let json = (try? JSONSerialization.data(withJSONObject: path)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
                a.append("chapter \(json)")
            }
            if let filter { a.append("filter \(filter)") }
            return "list_exercises (" + a.joined(separator: ", ") + ")"
        }
        let what: String, how: String
        // 不关联 PDF 的那一支（`EXERCISE-PLAN.md §33`）：按分组列（分组名 + 分组里面的小节），不按书
        if let p = scope.loosePath {
            var filter: String?
            if scope.isMistakes { filter = "mistakes" } else if case .starredChapter = scope { filter = "starred" }
            let which = filter == "mistakes" ? "the mistakes (错题本)" : filter == "starred" ? "the starred exercises (收藏)" : "the exercises"
            let g = p.first ?? ""
            let sub = Array(p.dropFirst())
            var a = ["group \"\(g)\""]
            if !sub.isEmpty {
                let json = (try? JSONSerialization.data(withJSONObject: sub)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
                a.append("chapter \(json)")
            }
            if let filter { a.append("filter \(filter)") }
            let place = g.isEmpty ? "that are not tied to a PDF and are in no group" : "of the group \"\(g)\" (questions not tied to a PDF)"
                + (sub.isEmpty ? "" : " in \(chapter(sub))")
            let n = count.map { ", \($0) question(s)" } ?? ""
            return AgentMention(
                kind: .exercises, id: scope.rowID, name: title, detail: "", uri: workspaceLink(ws).absoluteString,
                info: "A set of exercises (习题) in UniReader: \(which) \(place)\(n). List them with list_exercises (\(a.joined(separator: ", "))).")
        }
        switch scope {
        case .all: what = "all exercises in the workspace"; how = args(nil, nil, nil)
        case .wrong: what = "the user's mistake list (错题本)"; how = args(nil, nil, "mistakes")
        case .starred: what = "the user's starred exercises (收藏)"; how = args(nil, nil, "starred")
        case .document(let id): what = "the exercises of \(book(id))"; how = args(id, nil, nil)
        case .chapter(let id, let p): what = "the exercises of \(book(id)) in \(chapter(p))"; how = args(id, p, nil)
        case .wrongDocument(let id): what = "the mistakes (错题本) of \(book(id))"; how = args(id, nil, "mistakes")
        case .wrongChapter(let id, let p): what = "the mistakes (错题本) of \(book(id)) in \(chapter(p))"; how = args(id, p, "mistakes")
        case .starredDocument(let id): what = "the starred exercises (收藏) of \(book(id))"; how = args(id, nil, "starred")
        case .starredChapter(let id, let p): what = "the starred exercises (收藏) of \(book(id)) in \(chapter(p))"; how = args(id, p, "starred")
        }
        let n = count.map { ", \($0) question(s)" } ?? ""
        return AgentMention(
            kind: .exercises, id: scope.rowID, name: title, detail: "", uri: workspaceLink(ws).absoluteString,
            info: "A set of exercises (习题) in UniReader: \(what)\(n). List them with \(how).")
    }

    /// 一道习题（§15）。名字 = 练习页顶行那几样：「书名 · 第 12 页 · 题号 3」（没题号写题型），
    /// 同一本书里每章题号重来也分得开；位置 = 在练习页打开这道题的 `unireader://open?ex=` 链接（2026-11-12 起，§27）。
    /// 🔴 同 §8 不给内容：题干 / 选项 / 答案 / 作答都让 Agent 按 exercise_id 自己读。
    static func exercise(_ e: Exercise, in ws: WorkspaceManager) -> AgentMention {
        let doc = e.documentId.flatMap { ws.document(id: $0) }
        var parts: [String] = [doc?.title ?? e.group ?? L("Exercises")]   // 不关联 PDF 的题写分组名（§33）
        // 跨页的题印到哪一页（`EXERCISE-PLAN.md §26`）；不跨页 = nil
        let last: Int? = { guard let p = e.firstPage, let q = e.lastPage, q > p else { return nil }; return q }()
        if let p = e.firstPage {
            parts.append(last.map { String(format: L("Pages %d–%d"), p + 1, $0 + 1) } ?? String(format: L("Page %d"), p + 1))
        }
        parts.append(e.number.isEmpty ? ExercisePracticeView.kindName(e.kind) : String(format: L("No. %@"), e.number))
        // 链接 = 在练习页打开这道题（`EXERCISE-PLAN.md §27`；以前是 PDF 出处页，那个 Agent 经 list_exercises 的 link 拿）
        var link = workspaceLink(ws)
        link.exerciseId = e.id
        var place: [String] = []
        if !e.number.isEmpty { place.append("number \(e.number)") }
        if let p = e.page { place.append(last.map { "pages \(p + 1)–\($0 + 1)" } ?? "page \(p + 1)") }
        if let d = e.documentId { place.append("of \"\(doc?.title ?? d)\" (document_id \(d))") }
        if !e.chapter.isEmpty { place.append("chapter \(e.chapter.joined(separator: " > "))") }
        let ids = "[\"\(e.id)\"]"
        return AgentMention(
            kind: .exercise, id: e.id, name: parts.joined(separator: " · "),
            detail: e.chapter.last ?? e.section, uri: link.absoluteString,
            info: "One exercise (习题) in UniReader, a \(e.kind.wireName) question"
                + (place.isEmpty ? "" : ", " + place.joined(separator: ", "))
                + "; exercise_id \(e.id). Read the question, its options, reference answer, explanation, the user's note "
                + "and practice stats with list_exercises (exercise_ids \(ids)); the user's answers with "
                + "list_exercise_attempts (exercise_ids \(ids)). If it depends on a figure, look at it with render_exercise "
                + "(exercise_id \(e.id)); to take the user to it, open_exercises (exercise_id \(e.id)).")
    }

    /// PDF 页上的一条文字笔记（§25，阅读区图钉 / 气泡卡片右键）。名字 =「书名 · 第 94 页 · 批注「开头几个字」」：
    /// 同一页几条也分得开（开头取选中的原文；点批注没有原文，取正文的纯文字）；
    /// 位置 = 打开到这条笔记并展开气泡的 `unireader://open?note=` 链接（同右键「复制链接」）。
    /// 🔴 同 §8 不给内容：正文 / 引文让 Agent 按页经 list_annotations 自己读（名字里那几个字只为让人分得清）。
    static func annotation(_ n: TextNote, documentId d: String, in ws: WorkspaceManager) -> AgentMention {
        let title = ws.document(id: d)?.title ?? d
        let page = PageNo.external(n.page)
        let head = snippet(n.quote.isEmpty ? NoteMarkdown.plain(n.text) : n.quote)
        let what = head.isEmpty ? L("Note") : String(format: L("Note “%@”"), head)
        var link = workspaceLink(ws)
        link.documentId = d
        link.page = page
        link.noteId = n.id
        let id = n.id.uuidString
        let quoted = !n.quote.isEmpty
        return AgentMention(
            kind: .annotation, id: id,
            name: [title, String(format: L("Page %d"), page), what].joined(separator: " · "),
            detail: "", uri: link.absoluteString,
            info: "One text note (文字笔记, a note the user pinned on a PDF page) in UniReader: page \(page) of \"\(title)\" "
                + "(document_id \(d))" + (quoted ? ", attached to a passage the user selected" : "") + "; note id \(id). "
                + "Read its text" + (quoted ? " and the quoted passage" : "")
                + " with list_annotations (document_id \(d), kinds [\"note\"], pages \"\(page)\") — it is the note with id \(id). "
                + "To look at the page, render_page (document_id \(d), page \(page)); "
                + "change the note with update_annotations only when the user asks.")
    }

    /// 名字里用的开头几个字：空白并成一个空格，超过 `limit` 个字截断加「…」。
    private static func snippet(_ s: String, limit: Int = 12) -> String {
        let t = s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return t.count > limit ? String(t.prefix(limit)) + "…" : t
    }

    /// 工作区本身的 `unireader://` 链接（没有文件位置可给时的 uri）。
    private static func workspaceLink(_ ws: WorkspaceManager) -> DeepLink {
        var link = DeepLink()
        link.workspacePath = ws.folder?.path
        link.workspaceId = ws.store?.workspaceId
        return link
    }
}
