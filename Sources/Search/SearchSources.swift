import CryptoKit
import Foundation
import UniCore
import UniStore

/// 一本书的文件位置与内容指纹，第一次用时才查、查一次记住（同一份来源清单里指纹和读内容用的是同一个结果）。
/// 在索引的线程上用；加锁是因为闭包标了 `@Sendable`，不保证只在一条线程上调。
final class SearchPDFFileLookup: @unchecked Sendable {
    private let store: LibraryStore, folder: URL?, documentId: String
    private let lock = NSLock()
    private var cached: (hash: String, path: String?)?

    init(store: LibraryStore, folder: URL?, documentId: String) {
        self.store = store; self.folder = folder; self.documentId = documentId
    }

    func get() -> (hash: String, path: String?) {
        lock.lock(); defer { lock.unlock() }
        if let cached { return cached }
        Probe.hit(.searchFileLookup)   // 搜索来源查一本书的文件位置一次（应在索引线程上、每份清单每本书最多一次）
        if Thread.isMainThread { Probe.hit(.searchFileLookupOnMain) }
        let f = WorkspaceManager.fileInfo(store: store, folder: folder, documentId: documentId)
        let r = (f.hash, f.exists ? f.path : nil)
        cached = r
        return r
    }
}

/// 一个工作区里要进搜索索引的东西（`SEARCH-PLAN.md §2`）。在主线程上只抄下清单（文档 id / 标题 / 笔记文件），
/// 指纹和读内容都包进闭包，留给索引在自己的线程上做。
@MainActor
enum SearchSources {

    /// 这个工作区的索引身份：库里的 `workspace_id`（换路径、换盘都不变）；老库没有就按路径算一个。
    static func indexID(_ ws: WorkspaceManager) -> String? {
        if let id = ws.store?.workspaceId { return id }
        guard let p = ws.folder?.standardizedFileURL.path else { return nil }
        return "path-" + SHA256Hex.of(p).prefix(16)
    }

    /// `kinds` = 只要这几类来源；nil = 全部。「关联」只要 `md` + `ann`。
    static func all(for ws: WorkspaceManager, kinds: Set<SearchIndex.SourceKind>? = nil) -> [SearchIndex.Source] {
        guard let store = ws.store else { return [] }
        func want(_ k: SearchIndex.SourceKind) -> Bool { kinds?.contains(k) ?? true }
        var out: [SearchIndex.Source] = []
        out += documentSources(ws, store: store, annotations: want(.ann), pages: want(.pdf))
        if want(.md) { out += noteSources(ws) }
        out += workspaceSources(ws, store: store, want: want)
        return out
    }

    /// PDF 每页文字 + 每本书的批注。
    private static func documentSources(_ ws: WorkspaceManager, store: LibraryStore, annotations: Bool, pages wantPages: Bool)
        -> [SearchIndex.Source] {
        var out: [SearchIndex.Source] = []
        let provider = OCRBackend.current.providerID
        for d in ws.documents {
            let id = d.id, title = d.title
            if annotations {
                out.append(.init(key: SearchIndex.SourceKind.ann.key(id), title: title, stamp: {
                    annotationStamp(store: store, documentId: id)
                }, loadAll: { annotationChunks(store: store, documentId: id, title: title) }))
            }
            guard wantPages else { continue }
            // 文件在哪、内容指纹：查两次库 + 看一次文件在不在，**留到索引的线程上第一次用时再查**（2026-12-05 起）。
            // 原来在这里当场查，⌘P / `[[` 补全 / Agent 搜索每次都在主线程逐本书查一遍（书多、书在外置盘上时明显）。
            let pages = d.pageCount
            let file = SearchPDFFileLookup(store: store, folder: ws.folder, documentId: id)
            out.append(.init(key: SearchIndex.SourceKind.pdf.key(id), title: title, stamp: {
                let (hash, path) = file.get()
                let ocr = (try? store.ocrStamp(contentHash: hash, provider: provider)) ?? ""
                return "\(hash)|\(provider)|\(ocr)|\(path == nil ? 0 : 1)"
            }, load: {
                let (hash, path) = file.get()
                return await pdfChunks(store: store, id: id, title: title, hash: hash, path: path, pageCount: pages)
            }))
        }

        return out
    }

    /// Markdown 笔记（内建 Notes/ 与引用目录），连同笔记里的链接。
    private static func noteSources(_ ws: WorkspaceManager) -> [SearchIndex.Source] {
        var out: [SearchIndex.Source] = []
        for n in ws.allNotes {
            guard let url = ws.noteURL(n.ref) else { continue }
            let key = n.ref.key, title = n.title
            out.append(.init(key: SearchIndex.SourceKind.md.key(key), title: title, stamp: {
                let a = try? FileManager.default.attributesOfItem(atPath: url.path)
                let t = (a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                return "\(t)|\((a?[.size] as? NSNumber)?.int64Value ?? -1)"
            }, loadAll: {
                guard let text = MarkdownImport.readText(url) else { return .init(chunks: []) }
                let chunks = SearchText.markdownChunks(text).map {
                    SearchIndex.Chunk(.markdown, owner: key, line: $0.line, title: title, heading: $0.heading, body: $0.text)
                }
                // 笔记里的链接（`KNOWLEDGE-LINKS-PLAN.md §4`）：原样记，读的时候再解析
                let edges = KnowledgeLinks.occurrences(in: text).map {
                    SearchIndex.Edge(fromKind: SearchIndex.Kind.markdown.rawValue, fromOwner: key, fromLine: $0.line,
                                     kind: $0.kind == .wiki ? "wiki" : "url", target: $0.target, raw: $0.raw, context: $0.context)
                }
                return .init(chunks: chunks, edges: edges)
            }))
        }

        return out
    }

    /// 习题、Agent 记忆、Agent 对话记录、Agent 上下文。
    private static func workspaceSources(_ ws: WorkspaceManager, store: LibraryStore,
                                         want: (SearchIndex.SourceKind) -> Bool) -> [SearchIndex.Source] {
        var out: [SearchIndex.Source] = []
        // 习题、Agent 上下文、Agent 记忆：整个工作区各一个来源（条数 + 最新修改时间当指纹）
        let docTitles = Dictionary(ws.documents.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        if want(.ex) { out.append(.init(key: SearchIndex.SourceKind.ex.key("all"), title: "exercises", stamp: {
            let rows = (try? store.exercises()) ?? []
            return "\(rows.count)|\(rows.map(\.updatedAt).max()?.timeIntervalSince1970 ?? 0)"
        }, load: { exerciseChunks(store: store, docTitles: docTitles) })) }
        if want(.mem) { out.append(.init(key: SearchIndex.SourceKind.mem.key("all"), title: "agent memories", stamp: {
            let rows = (try? store.agentMemories()) ?? []
            return "\(rows.count)|\(rows.map(\.updatedAt).max()?.timeIntervalSince1970 ?? 0)"
        }, load: {
            ((try? store.agentMemories()) ?? []).flatMap { m in
                SearchText.chunks(m.content).map {
                    SearchIndex.Chunk(.memory, owner: m.id, title: AgentMemoryText.title(m.content),
                                      heading: m.agent, body: $0)
                }
            }
        })) }
        // Agent 对话记录（`ACP-AGENT-PLAN.md §22`）：**每段对话一个来源**——多了一轮只重建这一段
        // （开了语义搜索时也只给这一段算向量），整个工作区一个来源的话每轮都要把全部历史重算一遍
        if want(.conv) {
            for c in (try? store.recentAgentConversations(limit: 1_000_000)) ?? [] {
                let id = c.id, title = AgentMemoryText.conversationTitle(c.firstUserText)
                let stamp = "\(c.turns)|\(c.lastAt.timeIntervalSince1970)"
                out.append(.init(key: SearchIndex.SourceKind.conv.key(id), title: title, stamp: { stamp }, load: {
                    ((try? store.agentTurns(conversationId: id)) ?? []).enumerated().flatMap { i, t in
                        SearchText.chunks("User: \(t.userText)\n\nAgent: \(t.replyText)").map {
                            SearchIndex.Chunk(.conversation, owner: id, line: i + 1, title: title,
                                              heading: t.agent, body: $0)
                        }
                    }
                }))
            }
        }
        if want(.ctx) { out.append(.init(key: SearchIndex.SourceKind.ctx.key("all"), title: "agent contexts", stamp: {
            let rows = (try? store.agentContexts()) ?? []
            return "\(rows.count)|\(rows.map(\.updatedAt).max()?.timeIntervalSince1970 ?? 0)"
        }, load: {
            ((try? store.agentContexts()) ?? []).flatMap { c in
                SearchText.chunks(c.title + "\n\n" + c.summary).map {
                    SearchIndex.Chunk(.context, owner: c.id, title: c.title, heading: c.agent, body: $0)
                }
            }
        })) }
        return out
    }

    // MARK: - 各类内容 → 块（都在索引的线程上跑）

    /// 每页给哪份文字：`DocReader.pick`（与 `read_pages` 的 auto 同一条规则；OCR 已滤水印）。
    nonisolated static func pdfChunks(store: LibraryStore, id: String, title: String, hash: String, path: String?,
                                      pageCount: Int) async -> [SearchIndex.Chunk] {
        guard pageCount > 0 else { return [] }
        let all = Array(0..<pageCount)
        var texts = await DocReader.shared.ocrTexts(store: store, contentHash: hash, pages: all)
        // OCR 没认出东西的页才去读 PDF（`pick` 在这些页上可能改用 PDF 自带文字）
        let missing = all.filter { (texts[$0]?.count ?? 0) < DocReader.nativeMinChars }
        // 没 OCR 的页取 PDF 自带文字。每 40 页一批：读 PDF 的队列与 `read_pages` / `render_page` 共用，别让建索引一口气占住几十秒
        if let path {
            for start in stride(from: 0, to: missing.count, by: 40) {
                let batch = Array(missing[start..<min(start + 40, missing.count)])
                guard let native = try? await DocReader.shared.nativeTexts(path: path, pages: batch) else { break }
                for p in native { texts[p.index] = DocReader.pick(ocr: texts[p.index], native: p.native)?.text }
            }
        }
        var out: [SearchIndex.Chunk] = []
        for i in all {
            guard let t = texts[i] else { continue }
            for c in SearchText.chunks(t) {
                out.append(.init(.pdf, owner: id, page: i, title: title, body: c))
            }
        }
        return out
    }

    private static let annotationKinds = [TextNote.noteKind, Highlight.noteKind, Bookmark.noteKind, ImageNote.noteKind]

    nonisolated static func annotationStamp(store: LibraryStore, documentId: String) -> String {
        var n = 0, latest = 0.0
        for k in annotationKinds {
            let rows = (try? store.notes(documentId: documentId, kind: k)) ?? []
            n += rows.count
            latest = max(latest, rows.map(\.updatedAt.timeIntervalSince1970).max() ?? 0)
        }
        return "\(n)|\(latest)"
    }

    nonisolated static func annotationChunks(store: LibraryStore, documentId: String, title: String) -> SearchIndex.Loaded {
        var out: [SearchIndex.Chunk] = []
        var edges: [SearchIndex.Edge] = []
        func add(_ id: UUID, _ kind: String, _ page: Int, _ body: String) {
            let b = body.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !b.isEmpty else { return }
            out.append(.init(.annotation, owner: documentId, sub: id.uuidString, page: page, title: title, heading: kind, body: b))
        }
        /// 批注正文 / 图片说明里的链接（原文引用是 PDF 上的字，不看）
        func links(_ id: UUID, _ page: Int, _ text: String) {
            edges += KnowledgeLinks.occurrences(in: text).map {
                SearchIndex.Edge(fromKind: SearchIndex.Kind.annotation.rawValue, fromOwner: documentId, fromSub: id.uuidString, fromPage: page,
                                 kind: $0.kind == .wiki ? "wiki" : "url", target: $0.target, raw: $0.raw, context: $0.context)
            }
        }
        for r in (try? store.notes(documentId: documentId, kind: TextNote.noteKind)) ?? [] {
            if let n = TextNote(note: r) {
                add(n.id, "note", n.page, [n.quote, n.text].filter { !$0.isEmpty }.joined(separator: "\n"))
                links(n.id, n.page, n.text)
            }
        }
        for r in (try? store.notes(documentId: documentId, kind: Highlight.noteKind)) ?? [] {
            if let h = Highlight(note: r) { add(h.id, "highlight", h.page, h.quote) }
        }
        for r in (try? store.notes(documentId: documentId, kind: Bookmark.noteKind)) ?? [] {
            if let b = Bookmark(note: r) { add(b.id, "bookmark", b.page, b.title) }
        }
        for r in (try? store.notes(documentId: documentId, kind: ImageNote.noteKind)) ?? [] {
            if let m = ImageNote(note: r) {
                add(m.id, "image_note", m.page, m.caption)
                links(m.id, m.page, m.caption)
            }
        }
        return .init(chunks: out, edges: edges)
    }

    nonisolated static func exerciseChunks(store: LibraryStore, docTitles: [String: String]) -> [SearchIndex.Chunk] {
        var passages = Set<String>()   // 同一篇文章只随第一道题进索引一次（每道题各带一份，`EXERCISE-PLAN.md §32`）
        return ((try? store.exercises()) ?? []).compactMap { row -> SearchIndex.Chunk? in
            guard let e = Exercise(row: row) else { return nil }
            var parts = [e.payload.stem]
            if let p = e.payload.passage, let k = e.passageKey, passages.insert(k).inserted {
                parts.insert(([p.title ?? ""] + [p.text]).filter { !$0.isEmpty }.joined(separator: "\n"), at: 0)
            }
            parts += e.payload.options.map { "\($0.key). \($0.text)" }
            if !e.payload.answer.isEmpty { parts.append("答案 Answer: " + e.payload.answer.joined(separator: ", ")) }
            if let x = e.payload.explanation, !x.isEmpty { parts.append(x) }
            if !e.note.isEmpty { parts.append(e.note) }
            if !e.tags.isEmpty { parts.append(e.tags.map { "#\($0)" }.joined(separator: " ")) }
            let docTitle = e.documentId.flatMap { docTitles[$0] } ?? e.group ?? ""   // 不关联 PDF 的题写分组名
            let number = e.number.isEmpty ? "" : "\(e.number) "
            return .init(.exercise, owner: e.id, sub: e.documentId.map { "doc:\($0)" } ?? "", page: e.page,
                         title: docTitle.isEmpty ? number.trimmingCharacters(in: .whitespaces) : "\(docTitle) · \(number)".trimmingCharacters(in: .whitespaces),
                         heading: (e.chapterInGroup + [e.section]).filter { !$0.isEmpty }.joined(separator: " › "),
                         body: parts.filter { !$0.isEmpty }.joined(separator: "\n"))
        }
    }
}

enum SHA256Hex {
    static func of(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

