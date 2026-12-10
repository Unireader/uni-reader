#if DEBUG
import AppKit
import UniCore

/// MCP 工具结果的内容（`MCP-PLAN.md` §16.2 ①~⑤、§17.4 ②③④⑥，`TOC-REVIEW-PLAN.md §5.1` 第 3 条，原写「待用户实测」；
/// 分拣见 `records/MANUAL-CHECKS-TRIAGE.md`）。`mcpReadSchemas` 只核对结构，这里核对内容：命中页、出图、选区、跳转与返回、
/// 列表与会话一致、写入在文档开着 / 关着时各走对路、新建工作区拒绝已存在的路径、自建目录写进去读得回。
@MainActor
enum MCPContentCases {
    static func content(_ x: SelfTestContext) async throws {
        let catalog = x.app.mcp.catalog
        let ctx = MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: true)
        let wsPath = x.ws.folder?.path ?? ""
        func call(_ name: String, _ a: MCPObject = [:]) async throws -> MCPObject {
            try await catalog.call(name: name, arguments: a.merging(["workspace": wsPath]) { l, _ in l }, context: ctx)
        }
        func sc(_ r: MCPObject) -> MCPObject { (r["structuredContent"] as? MCPObject) ?? [:] }
        func failed(_ r: MCPObject) -> String? {
            r["isError"] as? Bool == true ? (((r["content"] as? [MCPObject])?.first?["text"] as? String) ?? "?") : nil
        }
        let s = x.s
        if x.pdfTab.docID != x.docId { x.pdfTab.select(x.docId) }

        // ① search_text：自测 PDF 第 p 页第 l 行末尾的数是 p*100+l（0 起），「lazy dog 205」在第 3 页
        let hits = (sc(try await call("search_text", ["document_id": x.docId, "query": "lazy dog 205"]))["hits"] as? [MCPObject]) ?? []
        x.check(hits.first?["page"] as? Int == 3 && (hits.first?["snippet"] as? String)?.contains("205") == true,
                "search_text 命中第 3 页、摘要带查询词（\(hits.count) 条，首条第 \(hits.first?["page"] ?? "-") 页）")
        let none = (sc(try await call("search_text", ["document_id": x.docId, "query": "lazy dog 205", "pages": "1-2"]))["hits"] as? [MCPObject]) ?? []
        x.check(none.isEmpty, "search_text 限定 1-2 页：不出第 3 页的命中")

        // ② render_page：内容里有图
        let img = try await call("render_page", ["document_id": x.docId, "page": 1])
        let images = ((img["content"] as? [MCPObject]) ?? []).filter { $0["type"] as? String == "image" }
        x.check(images.count == 1 && ((images.first?["data"] as? String)?.count ?? 0) > 1000, "render_page 回一张图")

        // ③ get_current_view.selection = 会话里的选区
        s.currentSelection = TextSelection(rects: [1: [CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.02)]], text: "自测选中的字")
        defer { s.currentSelection = nil }
        let view = sc(try await call("get_current_view"))
        let sel = view["selection"] as? MCPObject
        x.check(sel?["text"] as? String == "自测选中的字" && sel?["page"] as? Int == 2, "get_current_view 带出选区的文字与页（\(sel?["page"] ?? "-")）")

        // ④ goto 第 4 页 → 阅读区到位、跳转历史能返回原页
        _ = await x.goto(page: 0)
        let g = try await call("goto", ["document_id": x.docId, "page": 4])
        let arrived = await x.wait(5) { s.currentPageIndex == 3 }
        x.check(failed(g) == nil && arrived, "goto 第 4 页：阅读区到了（眼下第 \(s.currentPageIndex + 1) 页）")
        s.jumpBack()
        let back = await x.wait(5) { s.currentPageIndex == 0 }
        x.check(back, "goto 之后「返回」：回到第 1 页（眼下第 \(s.currentPageIndex + 1) 页）")

        // ⑤ ②③ 开着的文档：add_highlight / add_note 走会话；list_annotations 与会话一致
        let hl = sc(try await call("add_highlight", ["document_id": x.docId, "page": 2, "quote": "lazy dog 103", "color": "green"]))
        let note = sc(try await call("add_note", ["document_id": x.docId, "page": 2, "quote": "lazy dog 104", "text": "自测-MCP-笔记"]))
        let hlId = hl["id"] as? String, noteId = note["id"] as? String
        defer {
            s.highlights.removeAll { $0.id.uuidString == hlId }
            s.textNotes.removeAll { $0.id.uuidString == noteId }
            x.pdfTab.flushPersist()
        }
        x.check(hl["via"] as? String == "session" && s.highlights.contains { $0.id.uuidString == hlId && !$0.rects.isEmpty },
                "add_highlight（开着）：走会话、按引文铺出了框")
        x.check(note["via"] as? String == "session" && s.textNotes.contains { $0.id.uuidString == noteId && $0.text == "自测-MCP-笔记" },
                "add_note（开着）：走会话、正文对")
        let notFound = try await call("add_highlight", ["document_id": x.docId, "page": 2, "quote": "这句话页上没有"])
        x.check(failed(notFound) != nil && !s.highlights.contains { $0.quote == "这句话页上没有" }, "引文找不到：报错、不猜")
        let listed = sc(try await call("list_annotations", ["document_id": x.docId]))
        let lHl = Set(((listed["highlights"] as? [MCPObject]) ?? []).compactMap { $0["id"] as? String })
        let lNotes = Set(((listed["notes"] as? [MCPObject]) ?? []).compactMap { $0["id"] as? String })
        x.check(lHl == Set(s.highlights.map(\.id.uuidString)) && lNotes == Set(s.textNotes.map(\.id.uuidString)),
                "list_annotations 与会话里的高亮 / 批注一致（\(lHl.count) / \(lNotes.count)）")

        // ⑥ ④ 没开着的文档：走库，重开在
        let dir = x.out.appendingPathComponent("data/mcp-content", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let other = dir.appendingPathComponent("selftest-mcp-closed.pdf")
        try Fixtures.makeTextPDF(at: other, pages: 3)
        let doc = try await x.ws.importPDF(at: other).document
        let h2 = sc(try await call("add_highlight", ["document_id": doc.id, "page": 1, "quote": "lazy dog 3"]))
        let n2 = sc(try await call("add_note", ["document_id": doc.id, "page": 1, "quote": "lazy dog 4", "text": "关着写的"]))
        let b2 = sc(try await call("add_bookmark", ["document_id": doc.id, "page": 2, "title": "关着加的书签"]))
        x.check(h2["via"] as? String == "library" && n2["via"] as? String == "library", "关着的文档：高亮 / 批注走库")
        let listed2 = sc(try await call("list_annotations", ["document_id": doc.id]))
        func ids(_ k: String) -> Set<String> { Set(((listed2[k] as? [MCPObject]) ?? []).compactMap { $0["id"] as? String }) }
        x.check(ids("highlights").contains(h2["id"] as? String ?? "∅") && ids("notes").contains(n2["id"] as? String ?? "∅")
                && ids("bookmarks").contains(b2["id"] as? String ?? "∅"), "关着写的三条读得回来")

        // TOC 5.1-3：set_toc 写进去，get_document 读回的是自建目录；页码越界整批拒绝
        let toc: [MCPObject] = [["title": "第一章", "page": 1], ["title": "1.1 节", "page": 2, "level": 2]]
        let set = try await call("set_toc", ["document_id": doc.id, "entries": toc])
        let got = sc(try await call("get_document", ["document_id": doc.id]))
        func flat(_ list: [MCPObject]) -> [MCPObject] { list.flatMap { [$0] + flat(($0["children"] as? [MCPObject]) ?? []) } }   // 自建目录按层级嵌套给
        let entries = flat((got["toc"] as? [MCPObject]) ?? [])
        let titles = entries.map { $0["title"] as? String ?? "" }, levels = entries.map { $0["level"] as? Int ?? 0 }
        x.check(failed(set) == nil && got["toc_source"] as? String == "custom" && titles == ["第一章", "1.1 节"] && levels == [1, 2],
                "set_toc 写进去、get_document 读回自建目录（\(got["toc_source"] ?? "-")：\(titles) 层级 \(levels)）")
        var refused = false
        do { refused = failed(try await call("set_toc", ["document_id": doc.id, "entries": [["title": "越界", "page": 99]]])) != nil }
        catch is MCPInvalidParams { refused = true }
        let still = flat((sc(try await call("get_document", ["document_id": doc.id]))["toc"] as? [MCPObject]) ?? []).count
        x.check(refused && still == 2, "页码越界：报参数错误、原来的自建目录不动")

        // 17.4-⑥ create_workspace：补 .unrd、建出包；已存在的路径拒绝
        let wsDir = dir.appendingPathComponent("新建-\(UUID().uuidString.prefix(4))")
        let made = try await call("create_workspace", ["path": wsDir.path, "activate": false])
        let pkg = wsDir.appendingPathExtension(WorkspaceManager.packageExtension)
        x.check(failed(made) == nil && FileManager.default.fileExists(atPath: pkg.appendingPathComponent("UniReader/library.sqlite").path),
                "create_workspace：补了 .\(WorkspaceManager.packageExtension)、建出库" + (failed(made).map { "（\($0)）" } ?? ""))
        let again = try await call("create_workspace", ["path": pkg.path, "activate": false])
        x.check(failed(again) != nil, "同一路径再建：拒绝")
        for c in WorkspaceRegistry.shared.openManager(at: pkg)?.readers.all ?? [] { c.window?.close() }   // 开出来的那扇关掉
    }
}
#endif
