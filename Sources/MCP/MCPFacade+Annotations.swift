import AppKit
import CryptoKit
import Foundation
import UniCore
import UniStore

/// 改已有的批注（MCP `update_annotations`，`MCP-PLAN.md §32`，用户 2026-11-12）：文字笔记的正文 / 颜色 / 画法 / 类型 / 展开方式、
/// 高亮的颜色 / 画法、书签的名字、图片笔记的说明。此前只能删了重建（id 和 `unireader://…&note=` 链接都跟着变）。
///
/// 写法同 `deleteAnnotations`（方案 §9.3 两条路）：开着这篇的**每个**标签先 `flushPersist()` 结清 → 以库为准认 id →
/// 有一条认不出 / 改不了就整批不动 → 开着的改每个标签里的数组（文字 / 图片笔记走 `inkEdit` 进撤销栈，同界面编辑）再落库；
/// 没开就直接写库（`save*` 是按 id 覆盖）。🔴 文档开着时绝不直接写库：标签里的数组是真源，稍后按差异落库会把库里的改动盖回去。
extension MCPFacade {

    /// 一条修改。字段为 nil = 不改。
    struct AnnotationUpdate {
        var id: String
        var text: String?
        var title: String?
        /// `.some(nil)` = 清掉显式颜色（文字笔记回到按类型配色）。
        var color: InkColor??
        var colorName: String?
        var style: HighlightStyle?
        /// `.some(nil)` = 改回通用类型。
        var typeName: String??
        var display: NoteDisplay?

        var touchedFields: [String] {
            var f: [String] = []
            if text != nil { f.append("text") }
            if title != nil { f.append("title") }
            if color != nil { f.append("color") }
            if style != nil { f.append("style") }
            if typeName != nil { f.append("type") }
            if display != nil { f.append("display") }
            return f
        }
    }

    /// 这次要改的四种标注（键 = id），先从快照里取、改完再整批写。
    private struct AnnotationEdits {
        var notes: [UUID: TextNote]
        var highlights: [UUID: Highlight]
        var bookmarks: [UUID: Bookmark]
        var images: [UUID: ImageNote]
        var allIDs: [UUID] { Array(notes.keys) + Array(highlights.keys) + Array(bookmarks.keys) + Array(images.keys) }
    }

    func updateAnnotations(_ t: AnnotationTarget, updates: [AnnotationUpdate]) throws -> MCPObject {
        guard !updates.isEmpty else { throw MCPInvalidParams("updates must not be empty") }
        let tabs = t.ws.readers.tabs.filter { $0.docID == t.id }
        let snap = annotationSnapshot(t)   // 先结清再以库为准（开着时与标签里的一致）
        func byID<T: Identifiable>(_ xs: [T]) -> [T.ID: T] { Dictionary(xs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) }
        var e = AnnotationEdits(notes: byID(snap.notes), highlights: byID(snap.highlights),
                                bookmarks: byID(snap.bookmarks), images: byID(snap.images))
        let allIDs = e.allIDs
        let types = t.session?.noteTypes ?? t.ws.noteTypes()

        var problems: [String] = []
        var changed: [(id: UUID, kind: String, page: Int, fields: [String])] = []
        let now = Date.now
        for (i, u) in updates.enumerated() {
            let label = updates.count > 1 ? "updates[\(i)] " : ""
            let hit = MCPIDLookup.match(u.id, in: allIDs, id: \.uuidString)
            guard let id = hit.value else {
                problems.append("\(label)id '\(u.id)' " + (hit.isNone ? "not found (take ids from list_annotations)" : "matches several annotations; pass the full id"))
                continue
            }
            guard !changed.contains(where: { $0.id == id }) else { problems.append("\(label)id '\(u.id)' appears twice"); continue }
            let result: (kind: String, page: Int)?
            let problem: String?
            if var n = e.notes[id] {
                problem = Self.fieldProblem(u, "text note", ["text", "color", "style", "type", "display"], label)
                    ?? Self.apply(u, to: &n, types: types, label: label)
                n.updatedAt = now; e.notes[id] = n; result = ("note", n.page)
            } else if var h = e.highlights[id] {
                problem = Self.fieldProblem(u, "highlight", ["color", "style"], label) ?? Self.apply(u, to: &h, label: label)
                h.updatedAt = now; e.highlights[id] = h; result = ("highlight", h.page)
            } else if var b = e.bookmarks[id] {
                problem = Self.fieldProblem(u, "bookmark", ["title"], label) ?? Self.apply(u, to: &b, label: label)
                b.updatedAt = now; e.bookmarks[id] = b; result = ("bookmark", b.page)
            } else if var m = e.images[id] {
                // 图片笔记的「说明」就是它的文字（`text` 或 `title` 都认）
                problem = Self.fieldProblem(u, "image note", ["text", "title", "display"], label)
                if problem == nil {
                    if let c = u.text ?? u.title { m.caption = c }
                    if let d = u.display { m.display = d }
                }
                m.updatedAt = now; e.images[id] = m; result = ("image_note", m.page)
            } else {
                problem = nil; result = nil
            }
            if let problem { problems.append(problem); continue }
            if let result { changed.append((id, result.kind, result.page, u.touchedFields)) }
        }
        if !problems.isEmpty {
            throw MCPToolError(problems.joined(separator: "; ") + ". Nothing was changed.")
        }
        try writeAnnotationEdits(e, changed: changed.map { ($0.id, $0.kind) }, t: t, tabs: tabs)
        return ["document_id": t.id, "count": changed.count,
                "updated": changed.map { c -> MCPObject in
                    var o: MCPObject = ["id": c.id.uuidString, "kind": c.kind, "page": PageNo.external(c.page), "fields": c.fields,
                                        "link": link(t.ws, doc: t.id, page: PageNo.external(c.page), note: c.id)]
                    if c.kind == "bookmark", let b = e.bookmarks[c.id] { o["title"] = b.title }
                    return o
                },
                "via": tabs.isEmpty ? "library" : "session"]
    }

    /// 这条改动里有这种标注没有的字段 / 什么都没改 → 原因；否则 nil。
    private static func fieldProblem(_ u: AnnotationUpdate, _ kind: String, _ allowed: [String], _ label: String) -> String? {
        if u.touchedFields.isEmpty { return "\(label)nothing to change for \(kind) \(u.id)" }
        let bad = u.touchedFields.filter { !allowed.contains($0) }
        guard bad.isEmpty else { return "\(label)a \(kind) has no \(bad.joined(separator: "/")) (it can change \(allowed.joined(separator: ", ")))" }
        return nil
    }

    /// 文字批注：正文（没引文的不能改空）、颜色、画法、类型（按名字找，不分大小写；空 = 去掉类型）、显示方式。
    private static func apply(_ u: AnnotationUpdate, to n: inout TextNote, types: [NoteType], label: String) -> String? {
        if let text = u.text {
            if n.quote.isEmpty, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "\(label)a note without a quote needs text"
            }
            n.text = text
        }
        if let c = u.color { n.color = c }
        if let s = u.style { n.style = s }
        if let d = u.display { n.display = d }
        if let tn = u.typeName {
            if let name = tn, !name.isEmpty {
                guard let ty = types.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
                    return "\(label)note type '\(name)' does not exist; available: " + types.map(\.name).joined(separator: ", ")
                }
                n.typeId = ty.id
            } else {
                n.typeId = nil
            }
        }
        return nil
    }

    /// 高亮：颜色（不能清掉）、画法。
    private static func apply(_ u: AnnotationUpdate, to h: inout Highlight, label: String) -> String? {
        if let c = u.color {
            guard let c else { return "\(label)a highlight needs a color; it cannot be cleared" }
            h.color = c
        }
        if let s = u.style { h.style = s }
        return nil
    }

    /// 书签：名字（不能为空，去掉首尾空白）。
    private static func apply(_ u: AnnotationUpdate, to b: inout Bookmark, label: String) -> String? {
        if let title = u.title {
            guard Bookmark.validTitle(title) else { return "\(label)a bookmark title must not be empty" }
            b.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    /// 写回：没开着就直接写库；开着就写进各个标签的会话（笔记 / 高亮进撤销栈，同界面编辑），再同步落库。
    private func writeAnnotationEdits(_ e: AnnotationEdits, changed: [(id: UUID, kind: String)], t: AnnotationTarget,
                                      tabs: [DocTabModel]) throws {
        let ids = Set(changed.map(\.id))
        if tabs.isEmpty {
            for c in changed {
                switch c.kind {
                case "note": if let n = e.notes[c.id] { try t.ws.saveTextNote(documentId: t.id, n) }
                case "highlight": if let h = e.highlights[c.id] { try t.ws.saveHighlight(documentId: t.id, h) }
                case "bookmark": if let b = e.bookmarks[c.id] { try t.ws.saveBookmark(documentId: t.id, b) }
                default: if let m = e.images[c.id] { try t.ws.saveImageNote(documentId: t.id, m) }
                }
            }
            return
        }
        for tab in tabs {
            let s = tab.session
            if s.textNotes.contains(where: { ids.contains($0.id) }) || s.imageNotes.contains(where: { ids.contains($0.id) })
                || s.highlights.contains(where: { ids.contains($0.id) }) {
                s.inkEdit("Note", kind: .note) {   // 同界面编辑笔记 / 高亮：进撤销栈
                    for i in s.textNotes.indices { if let n = e.notes[s.textNotes[i].id], ids.contains(n.id) { s.textNotes[i] = n } }
                    for i in s.imageNotes.indices { if let m = e.images[s.imageNotes[i].id], ids.contains(m.id) { s.imageNotes[i] = m } }
                    for i in s.highlights.indices { if let h = e.highlights[s.highlights[i].id], ids.contains(h.id) { s.highlights[i] = h } }
                }
            }
            for i in s.bookmarks.indices { if let b = e.bookmarks[s.bookmarks[i].id], ids.contains(b.id) { s.bookmarks[i] = b } }
            tab.flushPersist()   // 同步落库，应答时库里已经是新的
        }
    }
}

// MARK: - update_document（改文档名 / 分组，`MCP-PLAN.md §32`）

extension MCPFacade {
    /// 改书库里文档的显示名（不改磁盘上的文件名，同侧栏「重命名…」）与分组（空串 = 未分组，同「移到分组」）。
    /// 2026-11-12 用户推翻方案 §7.13「不做改文档名」。
    func updateDocuments(ids: [String], title: String?, group: String?, workspacePath: String?) throws -> MCPObject {
        guard !ids.isEmpty else { throw MCPInvalidParams("pass document_id or document_ids") }
        let ws = try workspace(containing: ids, explicit: workspacePath)
        var newTitle: String?
        if let title {
            let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { throw MCPInvalidParams("title must not be empty") }
            guard ids.count == 1 else { throw MCPInvalidParams("title renames one document; pass a single document_id") }
            newTitle = t
        }
        if let newTitle, ws.document(id: ids[0])?.title != newTitle { ws.rename(documentId: ids[0], title: newTitle) }
        if let group { ws.setGroup(ids: ids, group: group) }   // 里面会 trim；`refresh()` 后标签 / 窗口标题、平板书库跟着变
        return ["workspace": workspaceDTO(ws),
                "documents": ids.compactMap { ws.document(id: $0) }.map { documentDTO(ws, $0) },
                "groups": ws.groups]
    }
}

extension MCPFacade {
    // MARK: - list_annotations（批 2）

    /// 文档开着 → 读 `DocSession` 的数组（内存真源，含节流中未落库的改动）；没开 → 读库。
    /// `pages`：页范围原文（`"3-7"`），按这本书的页数解析、筛选不限页数（原来按假的 10 万页解析，写错的页码静默接受，MS D7）。
    func annotations(documentId: String?, workspacePath: String?, kinds: Set<String>, pages pageSpec: String?) throws -> (json: MCPObject, text: String) {
        // 不走 `resolveTarget`：批注不需要文件在——文件丢了的文档照样有笔记
        let id = try documentIdOrActive(documentId)
        let (ws, doc) = try document(id, explicit: workspacePath)
        let pages = try pageSpec.map { Set(try PageNo.parse($0, pageCount: max(doc.pageCount, 1), limit: Int.max)) }
        let s = sessionsShowing(id).first?.session
        let snap = annotationSnapshot(documentId: id, in: ws)
        func inPages(_ p: Int) -> Bool { pages?.contains(p) ?? true }

        let types = s?.noteTypes ?? ws.noteTypes()
        func typeName(_ tid: UUID?) -> Any { tid.flatMap { t in types.first { $0.id == t }?.name } ?? NSNull() }

        var out: MCPObject = ["document_id": id, "title": doc.title, "link": link(ws, doc: id)]
        var lines: [String] = ["“\(doc.title)”"]

        func add(_ key: String, _ r: (value: Any, lines: [String])) { out[key] = r.value; lines += r.lines }
        if kinds.contains("note") { add("notes", listNotes(snap.notes, ws: ws, id: id, inPages: inPages, typeName: typeName)) }
        if kinds.contains("highlight") { add("highlights", listHighlights(snap.highlights, ws: ws, id: id, inPages: inPages)) }
        if kinds.contains("bookmark") { add("bookmarks", listBookmarks(snap.bookmarks, ws: ws, id: id, inPages: inPages)) }
        if kinds.contains("image_note") { add("image_notes", listImageNotes(snap.images, ws: ws, id: id, inPages: inPages)) }
        if kinds.contains("ai_thread") { add("ai_threads", listAIThreads(ws: ws, id: id, inPages: inPages)) }
        if kinds.contains("scratch_pad") {
            add("scratch_pads", listScratchPads(s?.scratchPads ?? ws.scratchPads(documentId: id), ws: ws, id: id, inPages: inPages))
        }
        if kinds.contains("ink") { add("ink", listInk(ws: ws, id: id, inPages: inPages)) }
        return (out, lines.joined(separator: "\n"))
    }

    private func listNotes(_ all: [TextNote], ws: WorkspaceManager, id: String, inPages: (Int) -> Bool, typeName: (UUID?) -> Any) -> (value: Any, lines: [String]) {
        let notes = all.filter { inPages($0.page) }
            .sorted { $0.page != $1.page ? $0.page < $1.page : $0.anchor.minY < $1.anchor.minY }
        let value: Any = notes.map { n -> MCPObject in
            var o: MCPObject = ["id": n.id.uuidString, "page": PageNo.external(n.page), "rect": Self.rectArray(n.anchor),
                                "quote": n.quote, "text": n.text, "type": typeName(n.typeId), "display": n.display.rawValue,
                                "style": n.style.rawValue,
                                "created_at": MCPJSON.iso(n.createdAt), "updated_at": MCPJSON.iso(n.updatedAt),
                                "link": link(ws, doc: id, note: n.id)]
            if let c = n.color { o["color"] = Self.hex(c) }   // 显式铺色才给；没设 = 按类型色
            if let src = n.source { o["source"] = ["kind": src.kind, "provider": src.provider, "url": src.url] as MCPObject }
            return o
        }
        var lines = [String]()
        lines.append("Notes (\(notes.count)):")
        lines += notes.map { "- p.\(PageNo.external($0.page)) [\($0.id.uuidString.prefix(8))] “\($0.quote.flattenedQuote.prefix(60))” → \($0.text.prefix(120))" }
        return (value, lines)
    }

    private func listHighlights(_ all: [Highlight], ws: WorkspaceManager, id: String, inPages: (Int) -> Bool) -> (value: Any, lines: [String]) {
        let hs = all.filter { inPages($0.page) }
            .sorted { $0.page != $1.page ? $0.page < $1.page : $0.anchor.minY < $1.anchor.minY }
        let value: Any = hs.map { h -> MCPObject in
            ["id": h.id.uuidString, "page": PageNo.external(h.page), "rect": Self.rectArray(h.anchor),
             "quote": h.quote, "color": Self.hex(h.color), "style": h.style.rawValue,
             "created_at": MCPJSON.iso(h.createdAt), "link": link(ws, doc: id, note: h.id)]
        }
        var lines = [String]()
        lines.append("Highlights (\(hs.count)):")
        lines += hs.map { "- p.\(PageNo.external($0.page)) [\($0.id.uuidString.prefix(8))] “\($0.quote.flattenedQuote.prefix(80))”" }
        return (value, lines)
    }

    private func listBookmarks(_ all: [Bookmark], ws: WorkspaceManager, id: String, inPages: (Int) -> Bool) -> (value: Any, lines: [String]) {
        let bs = all.filter { inPages($0.page) }.sorted(by: Bookmark.before)
        let value: Any = bs.map { b -> MCPObject in
            ["id": b.id.uuidString, "page": PageNo.external(b.page), "frac": b.frac, "title": b.title,
             "created_at": MCPJSON.iso(b.createdAt), "link": link(ws, doc: id, note: b.id)]
        }
        var lines = [String]()
        lines.append("Bookmarks (\(bs.count)):")
        lines += bs.map { "- p.\(PageNo.external($0.page)) [\($0.id.uuidString.prefix(8))] \($0.title)" }
        return (value, lines)
    }

    private func listImageNotes(_ all: [ImageNote], ws: WorkspaceManager, id: String, inPages: (Int) -> Bool) -> (value: Any, lines: [String]) {
        let ims = all.filter { inPages($0.page) }
            .sorted { $0.page != $1.page ? $0.page < $1.page : $0.anchor.minY < $1.anchor.minY }
        let value: Any = ims.map { im -> MCPObject in
            var o: MCPObject = ["id": im.id.uuidString, "page": PageNo.external(im.page), "rect": Self.rectArray(im.anchor),
                                "caption": im.caption, "image_sha256": im.image, "link": link(ws, doc: id, note: im.id)]
            switch im.source {
            case let .pdf(page, rect, pages):
                o["from"] = ["kind": "pdf", "page": PageNo.external(page), "rect": Self.rectArray(rect), "pages": pages] as MCPObject
            case let .file(name):
                o["from"] = ["kind": "file", "name": name] as MCPObject
            }
            return o
        }
        var lines = [String]()
        lines.append("Image notes (\(ims.count)):")
        lines += ims.map { "- p.\(PageNo.external($0.page)) [\($0.id.uuidString.prefix(8))] \($0.caption.isEmpty ? "(no caption)" : $0.caption.prefix(80))" }
        return (value, lines)
    }

    private func listAIThreads(ws: WorkspaceManager, id: String, inPages: (Int) -> Bool) -> (value: Any, lines: [String]) {
        let ts = ws.aiThreads(documentId: id).filter { inPages($0.page) }.sorted { $0.page < $1.page }
        let value: Any = ts.map { t -> MCPObject in
            ["id": t.id.uuidString, "page": PageNo.external(t.page), "provider": t.provider, "url": t.url,
             "title": t.title, "state": t.state == .ok ? "ok" : "suspect", "created_at": MCPJSON.iso(t.createdAt),
             "link": link(ws, doc: id, page: PageNo.external(t.page))]
        }
        var lines = [String]()
        lines.append("AI threads (\(ts.count)):")
        lines += ts.map { "- p.\(PageNo.external($0.page)) \($0.provider) \($0.title.isEmpty ? $0.url : $0.title)" }
        return (value, lines)
    }

    private func listScratchPads(_ all: [ScratchPad], ws: WorkspaceManager, id: String, inPages: (Int) -> Bool) -> (value: Any, lines: [String]) {
        let ps = all.filter { inPages($0.anchorPage) }.sorted { $0.anchorPage < $1.anchorPage }
        let value: Any = ps.map { p -> MCPObject in
            ["id": p.id.uuidString, "page": PageNo.external(p.anchorPage), "title": p.title,
             "anchor": [p.anchorX, p.anchorY], "link": link(ws, doc: id, page: PageNo.external(p.anchorPage), frac: p.anchorY)]
        }
        var lines = [String]()
        lines.append("Scratch pads (\(ps.count)):")
        lines += ps.map { "- p.\(PageNo.external($0.anchorPage)) \($0.title.isEmpty ? "(untitled)" : $0.title)" }
        return (value, lines)
    }

    private func listInk(ws: WorkspaceManager, id: String, inPages: (Int) -> Bool) -> (value: Any, lines: [String]) {
        let sums = ((try? ws.store?.inkPageSummaries(documentId: id)) ?? []).filter { inPages($0.page) }.sorted { $0.page < $1.page }
        let value: Any = ["pages": sums.map { ["page": PageNo.external($0.page), "count": $0.count] as MCPObject },
                      "total": sums.reduce(0) { $0 + $1.count }] as MCPObject
        var lines = [String]()
        lines.append("Ink: \(sums.reduce(0) { $0 + $1.count }) strokes on \(sums.count) pages" +
                     (sums.isEmpty ? "" : " (" + sums.prefix(30).map { "p.\(PageNo.external($0.page))×\($0.count)" }.joined(separator: ", ") + (sums.count > 30 ? ", …" : "") + ")"))
        return (value, lines)
    }

    // MARK: - 写入（批 3，方案 §9.3）

    /// 批注读写的目标：文档在哪个工作区、开没开（🔴 写：开着就只许改 `DocSession` 的数组——直接写库会被对账当成
    /// 「内存里没有的行」删掉；没开才走 `WorkspaceManager.save*`）。原名 `WriteTarget`，只读的 `links` 也用它，2026-12-10 改名（MS G11）。
    struct AnnotationTarget {
        var id: String
        var title: String
        var ws: WorkspaceManager
        var session: DocSession?
        var pageCount: Int
        /// 文件路径 + hash（找引文用；文件丢了也能写书签/笔记，所以是可选的）
        var path: String?
        var contentHash: String
        /// 扫描页对齐参数（没开为 nil）：找引文得到的行框要落在对齐后的页面上。
        var align: ScanAlignTable? = nil
    }

    /// 一篇文档此刻的全部批注。
    struct AnnotationSnapshot {
        var notes: [TextNote]
        var highlights: [Highlight]
        var bookmarks: [Bookmark]
        var images: [ImageNote]
    }

    /// 读批注一律走这里（清理方案 T8 / MS D8：原来列表 / 关联「开着读标签、没开读库」，删改「先结清再读库」两种）：
    /// 开着这篇的**每个**标签先 `flushPersist()` 结清（节流中没落库的改动进库），再以库为准读。
    func annotationSnapshot(documentId id: String, in ws: WorkspaceManager) -> AnnotationSnapshot {
        ws.readers.tabs.filter { $0.docID == id }.forEach { $0.flushPersist() }
        return AnnotationSnapshot(notes: ws.textNotes(documentId: id), highlights: ws.highlights(documentId: id),
                                  bookmarks: ws.bookmarks(documentId: id), images: ws.imageNotes(documentId: id))
    }
    func annotationSnapshot(_ t: AnnotationTarget) -> AnnotationSnapshot { annotationSnapshot(documentId: t.id, in: t.ws) }

    func annotationTarget(documentId: String?, workspacePath: String?) throws -> AnnotationTarget {
        let id = try documentIdOrActive(documentId)
        let (ws, doc) = try document(id, explicit: workspacePath)
        let session = sessionsShowing(id).first?.session
        let f = ws.fileInfo(documentId: id)
        let hash = session?.contentHash.isEmpty == false ? session!.contentHash : f.hash
        let pageCount = session?.pdf?.pageCount ?? doc.pageCount
        return AnnotationTarget(id: id, title: doc.title, ws: ws, session: session,
                           pageCount: pageCount,
                           path: f.exists ? f.path : nil, contentHash: hash,
                           align: session.map { $0.scanAlign } ?? ws.scanAlign(contentHash: hash, pageCount: pageCount))
    }

    func addBookmark(_ t: AnnotationTarget, page: Int, frac: Double, title: String) throws -> MCPObject {
        guard Bookmark.validTitle(title) else { throw MCPInvalidParams("title must not be empty") }
        let idx = try PageNo.index(page, pageCount: t.pageCount)
        let f = min(max(frac, 0), 1)
        let b: Bookmark
        if let s = t.session {
            guard let made = s.addBookmark(page: idx, frac: f, title: title) else { throw MCPToolError("could not add bookmark") }
            b = made
        } else {
            b = Bookmark(page: idx, frac: f, title: title.trimmingCharacters(in: .whitespacesAndNewlines))
            try t.ws.saveBookmark(documentId: t.id, b)
        }
        return ["id": b.id.uuidString, "document_id": t.id, "page": page, "frac": f, "title": b.title,
                "via": t.session == nil ? "library" : "session"]
    }

    func addNote(_ t: AnnotationTarget, page: Int, text: String, quote: String, rects: [CGRect]?, anchorRect: CGRect?,
                 typeName: String?, display: NoteDisplay, client: String) throws -> MCPObject {
        let idx = try PageNo.index(page, pageCount: t.pageCount)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if quote.isEmpty, trimmed.isEmpty { throw MCPInvalidParams("a note without a quote needs text") }
        let types = t.session?.noteTypes ?? t.ws.noteTypes()
        var typeId: UUID? = nil
        if let typeName, !typeName.isEmpty {
            guard let ty = types.first(where: { $0.name.caseInsensitiveCompare(typeName) == .orderedSame }) else {
                let names = types.map(\.name).joined(separator: ", ")
                throw MCPToolError("note type '\(typeName)' does not exist; available: \(names.isEmpty ? "(none)" : names)")
            }
            typeId = ty.id
        }
        // 锚点：行框 → 行框包围盒；只给了矩形 → 它；都没有 → 页左上一条横条（方案 §7.13）
        let lineRects: [CGRect]
        let anchor: CGRect
        if let rects, !rects.isEmpty {
            lineRects = rects
            anchor = rects.reduce(CGRect.null) { $0.union($1) }
        } else if let anchorRect {
            lineRects = [anchorRect]
            anchor = anchorRect
        } else {
            anchor = CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.02)
            lineRects = []
        }
        let note = TextNote(page: idx, anchor: anchor, quote: quote, text: text, rects: lineRects, typeId: typeId,
                            source: NoteSource(kind: NoteSource.agentKind, provider: client, url: "", threadId: nil, at: .now),
                            display: display)
        if let s = t.session {
            s.inkEdit("Note", kind: .note) { s.textNotes.append(note) }   // 进撤销栈，同界面新建
        } else {
            try t.ws.saveTextNote(documentId: t.id, note)
        }
        return ["id": note.id.uuidString, "document_id": t.id, "page": page, "rect": Self.rectArray(anchor),
                "type": typeId == nil ? NSNull() : (typeName ?? ""), "via": t.session == nil ? "library" : "session"]
    }

    func addHighlight(_ t: AnnotationTarget, page: Int, quote: String, rects: [CGRect], color: InkColor, colorName: String,
                      style: HighlightStyle) throws -> MCPObject {
        let idx = try PageNo.index(page, pageCount: t.pageCount)
        guard !rects.isEmpty else { throw MCPToolError("quote not found on page \(page)") }
        let bbox = rects.reduce(CGRect.null) { $0.union($1) }
        let h = Highlight(page: idx, anchor: bbox.isNull ? .zero : bbox, quote: quote, rects: rects, color: color, style: style)
        if let s = t.session { s.addHighlights([h]) } else { try t.ws.saveHighlight(documentId: t.id, h) }   // 同界面铺高亮：进撤销栈
        return ["id": h.id.uuidString, "document_id": t.id, "page": page, "rect": Self.rectArray(h.anchor),
                "color": colorName, "style": style.rawValue, "via": t.session == nil ? "library" : "session"]
    }

    /// 删批注：高亮 / 文字笔记 / 书签 / 图片笔记，按 id（完整 UUID，或 `list_annotations` 文字输出里那 8 位前缀）。
    /// 2026-10-03 用户要求加，推翻方案 §14 第 9 条「不提供删除」，见 §21。
    ///
    /// 🔴 **先整批归档进回收站、成功了才删**（红线 11）；有一个 id 对不上就整批不动。
    /// 🔴 开着的标签先 `flushPersist()`：刚建的批注可能还排在异步对账里没进库，不补齐就归档不到。
    /// 删时**每个**显示这篇的标签都要从数组里拿掉（只删库的话，还拿着它的标签一改它就又写回去了），
    /// 按工作区筛——离线镜像里文档 id 相同。最后再按 id 直接删一遍库行（幂等），兜住没有标签拿着的那些。
    func deleteAnnotations(_ t: AnnotationTarget, ids raw: [String]) throws -> MCPObject {
        guard let store = t.ws.store else { throw MCPToolError("the workspace is not open") }
        let tabs = t.ws.readers.tabs.filter { $0.docID == t.id }
        let snap = annotationSnapshot(t)

        struct Item { let id: UUID; let kind: String; let page: Int; let label: String; let image: String? }
        var all: [Item] = []
        all += snap.notes.map {
            Item(id: $0.id, kind: "note", page: $0.page, label: $0.quote.isEmpty ? $0.text : $0.quote, image: nil)
        }
        all += snap.highlights.map { Item(id: $0.id, kind: "highlight", page: $0.page, label: $0.quote, image: nil) }
        all += snap.bookmarks.map { Item(id: $0.id, kind: "bookmark", page: $0.page, label: $0.title, image: nil) }
        all += snap.images.map {
            Item(id: $0.id, kind: "image_note", page: $0.page, label: $0.caption, image: $0.image)
        }

        var picked: [Item] = [], missing: [String] = [], ambiguous: [String] = []
        for r in raw {
            switch MCPIDLookup.match(r, in: all, id: { $0.id.uuidString }) {
            case .none: missing.append(r)
            case .many: ambiguous.append(r)
            case .one(let it): if !picked.contains(where: { $0.id == it.id }) { picked.append(it) }
            }
        }
        if !missing.isEmpty {
            throw MCPToolError("not found in “\(t.title)”: \(missing.joined(separator: ", ")). Take ids from list_annotations; only highlights, text notes, bookmarks and image notes can be deleted. Nothing was deleted.")
        }
        if !ambiguous.isEmpty {
            throw MCPToolError("these id prefixes match more than one annotation: \(ambiguous.joined(separator: ", ")); pass the full ids. Nothing was deleted.")
        }
        guard !picked.isEmpty else { throw MCPInvalidParams("ids must not be empty") }

        let head = String(picked[0].label.flattenedQuote.prefix(24))
        let title = head.isEmpty ? L("Annotations")
            : picked.count == 1 ? "“\(head)”" : String(format: L("“%@” and %d more"), head, picked.count - 1)
        guard Trash.archiveNotes(store: store, documentId: t.id, documentTitle: t.title,
                                 ids: picked.map(\.id), title: title) != nil else {
            throw MCPToolError("could not move them to Recently Deleted, so nothing was deleted")
        }

        let gone = Set(picked.map(\.id))
        for tab in tabs {
            let s = tab.session
            if s.textNotes.contains(where: { gone.contains($0.id) }) || s.imageNotes.contains(where: { gone.contains($0.id) })
                || s.highlights.contains(where: { gone.contains($0.id) }) {
                s.inkEdit("Delete", kind: .delete) {   // 同界面删笔记 / 高亮：进撤销栈
                    s.textNotes.removeAll { gone.contains($0.id) }
                    s.imageNotes.removeAll { gone.contains($0.id) }
                    s.highlights.removeAll { gone.contains($0.id) }
                }
            }
            if s.bookmarks.contains(where: { gone.contains($0.id) }) { s.bookmarks.removeAll { gone.contains($0.id) } }
            tab.flushPersist()   // 删除同步落库，应答时库里已经没了
        }
        for it in picked {
            switch it.kind {
            case "note": try t.ws.deleteTextNote(id: it.id)
            case "highlight": try t.ws.deleteHighlight(id: it.id)
            case "bookmark": try t.ws.deleteBookmark(id: it.id)
            default: try t.ws.deleteImageNote(id: it.id, image: it.image ?? "")
            }
        }
        return ["document_id": t.id, "count": picked.count, "trash_item": title,
                "deleted": picked.map { ["id": $0.id.uuidString, "kind": $0.kind, "page": PageNo.external($0.page),
                                         "label": String($0.label.flattenedQuote.prefix(80))] as MCPObject },
                "via": tabs.isEmpty ? "library" : "session"]
    }

    func afterImport(_ ws: WorkspaceManager, _ doc: LibDocument, group: String?) -> MCPObject {
        if let group, !group.isEmpty { ws.setGroup(documentId: doc.id, group: group) }
        let fresh = ws.document(id: doc.id) ?? doc
        return documentDTO(ws, fresh)
    }

    func createWorkspace(path: String, activate: Bool) throws -> MCPObject {
        var p = (path as NSString).expandingTildeInPath
        if (p as NSString).pathExtension.lowercased() != WorkspaceManager.packageExtension {
            p = (p as NSString).appendingPathExtension(WorkspaceManager.packageExtension) ?? p
        }
        let url = URL(fileURLWithPath: p).standardizedFileURL
        // 🔴 界面那条 `createWorkspace(at:)` 会覆盖「已存在但不是工作区」的路径（保存面板确认过「替换」）；
        // Agent 没有那句确认，已存在一律拒绝
        guard !FileManager.default.fileExists(atPath: url.path) else {
            throw MCPToolError("path already exists: \(url.path); pick a new path")
        }
        do { try WorkspaceManager.createWorkspace(at: url) } catch {
            throw MCPToolError("cannot create workspace: \(error.localizedDescription)")
        }
        guard let delegate = AppDelegate.shared else { throw MCPToolError("app is not ready") }
        let c = try delegate.makeReaderWindow(workspacePath: url.path, docId: nil, activate: activate)
        WorkspaceRegistry.shared.rememberRecent(url)
        return ["workspace": workspaceDTO(c.workspace), "window_id": c.windowId.uuidString]
    }

    func runOCR(documentId: String?, workspacePath: String?, pages: [Int]?) throws -> MCPObject {
        let t = try annotationTarget(documentId: documentId, workspacePath: workspacePath)
        guard OCRBackend.current.isReady else {
            throw MCPToolError("no OCR engine is configured in UniReader › Settings › Reading")
        }
        // 交给工作区的后台 OCR（`OCRJobs`）：书不用开着，关了标签也照跑；开着的标签识别完一页就显示一页
        t.session?.ocrEnabled = true
        let jobs = t.ws.ocrJobs
        guard jobs.enqueue(documentId: t.id, pages: pages, front: false), let p = jobs.progress(documentId: t.id) else {
            throw MCPToolError("cannot open the PDF file of this document")
        }
        return ["document_id": t.id, "requested": pages?.count ?? p.total, "pending": p.pending, "done": p.stored,
                "total": p.total]
    }
}
