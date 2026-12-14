#if DEBUG
import AppKit
import UniCore
import UniStore

/// MCP 工具经工具表真调一遍（清理方案 T8）：入参读取器与 id 前缀解析在真工具里生效（模块测试只测得到函数本身）。
@MainActor
enum MCPCases {
    /// 清理方案 80.10 把 `import_exercises` 的处理拆成几个函数：逐题校验、文章、分组照旧。
    static func importExercises(_ x: SelfTestContext) async throws {
        let catalog = x.app.mcp.catalog
        let ctx = MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: true)
        let wsPath = x.ws.folder?.path ?? ""
        func call(_ a: MCPObject) async throws -> MCPObject {
            let r = try await catalog.call(name: "import_exercises", arguments: a.merging(["workspace": wsPath]) { l, _ in l }, context: ctx)
            return (r["structuredContent"] as? MCPObject) ?? [:]
        }
        let stamp = String(UInt32.random(in: 0..<UInt32.max))
        let good: MCPObject = ["page": 3, "number": "自测\(stamp)-1", "type": "single", "stem": "一加一等于几？",
                               "options": [["key": "A", "text": "1"], ["key": "B", "text": "2"]], "answer": "B", "answer_source": "book"]
        let noPage: MCPObject = ["number": "自测\(stamp)-2", "stem": "缺页码", "type": "subjective"]
        let badPassage: MCPObject = ["page": 3, "number": "自测\(stamp)-3", "stem": "", "passage": "没有这篇",
                                     "options": [["key": "A", "text": "x"], ["key": "B", "text": "y"]]]
        let r = try await call(["document_id": x.docId, "exercises": [good, noPage, badPassage], "chapters": "none"])
        let results = (r["results"] as? [MCPObject]) ?? []
        let reasons = results.compactMap { $0["reason"] as? String }
        x.check(r["created"] as? Int == 1 && r["rejected"] as? Int == 2, "导入到 PDF：1 道新建、2 道退回（实际 \(r["created"] ?? "-") / \(r["rejected"] ?? "-")）")
        x.check(results.first?["page"] as? Int == 3, "存下的那道页码对外 1 起（\(results.first?["page"] ?? "-")）")
        x.check(reasons.contains("page is required") && reasons.contains { $0.contains("没有这篇") },
                "退回原因：缺页码、文章不在 passages（\(reasons)）")
        let g = try await call(["group": "自测导入\(stamp)", "exercises": [noPage]])
        x.check(g["created"] as? Int == 1 && g["group"] as? String == "自测导入\(stamp)" && g["document_id"] == nil,
                "导入到分组：不要页码、没有文档（\(g)）")
        let ids = (results + ((g["results"] as? [MCPObject]) ?? [])).compactMap { $0["id"] as? String }
        try x.ws.trashExercises(ids: ids)
    }

    /// 清理方案 80.11 把 `MCPFacade.updateAnnotations` 拆成按种类的几个函数：改法、校验、整批不改照旧。
    static func updateAnnotations(_ x: SelfTestContext) async throws {
        let catalog = x.app.mcp.catalog
        let ctx = MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: true)
        let wsPath = x.ws.folder?.path ?? ""
        let s = x.s
        let note = TextNote(page: 1, anchor: CGRect(x: 0.2, y: 0.2, width: 0.1, height: 0.02), quote: "", text: "原文", rects: [])
        let hl = Highlight(page: 1, anchor: CGRect(x: 0.1, y: 0.5, width: 0.3, height: 0.02), quote: "高亮",
                           rects: [CGRect(x: 0.1, y: 0.5, width: 0.3, height: 0.02)], color: Highlight.palette[0].color)
        s.textNotes.append(note)
        s.addHighlights([hl])
        let bm = s.addBookmark(page: 1, frac: 0.2, title: "旧书签")
        defer {
            s.textNotes.removeAll { $0.id == note.id }
            s.highlights.removeAll { $0.id == hl.id }
            if let bm { s.deleteBookmark(id: bm.id) }
        }
        x.pdfTab.flushPersist()
        func call(_ updates: [MCPObject]) async throws -> MCPObject {
            try await catalog.call(name: "update_annotations",
                                   arguments: ["document_id": x.docId, "workspace": wsPath, "updates": updates], context: ctx)
        }
        func errorText(_ r: MCPObject) -> String? {
            r["isError"] as? Bool == true ? ((r["content"] as? [MCPObject])?.first?["text"] as? String) : nil
        }
        // 一条不合规（高亮没有书名）：整批不改
        let bad = try await call([["id": note.id.uuidString, "text": "不该写进去"], ["id": hl.id.uuidString, "title": "x"]])
        x.check(errorText(bad)?.contains("a highlight has no title") == true && s.textNotes.first { $0.id == note.id }?.text == "原文",
                "有一条不合规：报原因、整批不改（\(errorText(bad) ?? "没报错")）")
        let r = try await call([["id": note.id.uuidString, "text": "新正文"],
                                ["id": String(hl.id.uuidString.prefix(8)), "style": "underline"],
                                ["id": bm?.id.uuidString ?? "-", "title": "  新书签  "]])
        let got = (r["structuredContent"] as? MCPObject) ?? [:]
        x.check(got["count"] as? Int == 3 && got["via"] as? String == "session", "三条都改了、走开着的标签（\(got["count"] ?? "-") / \(got["via"] ?? "-")）")
        x.check(s.textNotes.first { $0.id == note.id }?.text == "新正文"
                && s.highlights.first { $0.id == hl.id }?.style == .underline
                && s.bookmarks.first { $0.id == bm?.id }?.title == "新书签",
                "会话里：批注正文、高亮画法、书签名（去掉首尾空白）都换了")
        let dup = try await call([["id": note.id.uuidString, "text": "a"], ["id": note.id.uuidString, "text": "b"]])
        x.check(errorText(dup)?.contains("appears twice") == true, "同一条给两次：报重复（\(errorText(dup) ?? "没报错")）")
    }

    static func args(_ x: SelfTestContext) async throws {
        let catalog = x.app.mcp.catalog
        let ctx = MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: true)
        let wsPath = x.ws.folder?.path ?? ""
        func call(_ name: String, _ a: MCPObject) async throws -> MCPObject {
            try await catalog.call(name: name, arguments: a.merging(["workspace": wsPath]) { l, _ in l }, context: ctx)
        }
        func invalid(_ name: String, _ a: MCPObject) async -> String? {
            do { _ = try await call(name, a); return nil } catch let e as MCPInvalidParams { return e.message } catch { return "\(error)" }
        }
        func failed(_ r: MCPObject) -> String? {
            guard r["isError"] as? Bool == true else { return nil }
            return ((r["content"] as? [MCPObject])?.first?["text"] as? String) ?? "?"
        }

        // 小数参数收字符串（原来 "0.5" 静默变 0，P0-24）
        let before = Set(x.s.bookmarks.map(\.id))
        let r = try await call("add_bookmark", ["document_id": x.docId, "page": 2, "frac": "0.5", "title": "自测-MCP-书签"])
        let made = (r["structuredContent"] as? MCPObject).flatMap { $0["id"] as? String }
        x.check(failed(r) == nil && made != nil, "add_bookmark 成功" + (failed(r).map { "：\($0)" } ?? ""))
        let b = x.s.bookmarks.first { !before.contains($0.id) }
        x.check(b?.frac == 0.5, "frac 传字符串 \"0.5\" 当 0.5（得到 \(b?.frac ?? -1)）")
        x.check(await invalid("add_bookmark", ["document_id": x.docId, "page": 2, "frac": true, "title": "x"]) == "argument 'frac' must be a number",
                "frac 传 true 报参数错误，不当 1")

        // id 前 8 位删得掉；写错的整批不删
        if let made {
            let bad = try await call("delete_annotations", ["document_id": x.docId, "ids": [String(made.prefix(8)), "nope1234"]])
            x.check(failed(bad)?.contains("nope1234") == true && x.s.bookmarks.contains { $0.id.uuidString == made },
                    "一个找不到：报出来、整批不删")
            let del = try await call("delete_annotations", ["document_id": x.docId, "ids": [String(made.prefix(8)).lowercased()]])
            x.check(failed(del) == nil && !x.s.bookmarks.contains { $0.id.uuidString == made }, "小写的 8 位前缀删得掉" + (failed(del).map { "：\($0)" } ?? ""))
        }

        // 数组里混了别的类型：报错带下标（原来悄悄丢掉）
        x.check(await invalid("delete_annotations", ["document_id": x.docId, "ids": ["abc", 3]]) == "argument 'ids[1]' must be a string",
                "ids 里混数字：报 ids[1]")
        x.check(await invalid("search", ["query": "矛盾", "kinds": ["pdf", 7]]) == "argument 'kinds[1]' must be a string",
                "search 的 kinds 混数字：报 kinds[1]")
        x.check(await invalid("goto", ["document_id": x.docId, "page": 1, "frac": "half"]) == "argument 'frac' must be a number",
                "goto 的 frac 不是数：报参数错误")

        // 超出 schema 范围的数：工具表夹到边上照常做（处理函数里不再各自手写夹取）
        let many = try await call("list_memories", ["limit": 5000])
        x.check(failed(many) == nil, "list_memories 的 limit 传 5000：夹到 100 照常返回" + (failed(many).map { "：\($0)" } ?? ""))

        // 「跟随 Agent」关着：内置 Agent 的导航一律不动（MCPCatalog 统一拦），外部客户端照常
        let agentCtx = MCPCallContext(clientName: "selftest-agent", clientVersion: "", writesEnabled: true, fromInAppAgent: true)
        catalog.followEnabled = { false }
        defer { catalog.followEnabled = { AgentFollow.enabled } }
        let declined = try await catalog.call(name: "goto", arguments: ["document_id": x.docId, "page": 3, "workspace": wsPath], context: agentCtx)
        await x.sleep(0.2)
        let keys = Set(((declined["structuredContent"] as? MCPObject) ?? [:]).keys)
        x.check(((declined["content"] as? [MCPObject])?.first?["text"] as? String) == AgentFollow.declined && keys == [MCPToolResult.messageKey],
                "跟随关着：内置 Agent 的 goto 没走到处理函数（结果里没有 session_id）、回话说明没动")
        catalog.followEnabled = { AgentFollow.enabled }

        // open_schedule 是导航级：写入开关关着也打得开（决策 14）
        let readOnly = MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: false)
        let sched = try await catalog.call(name: "open_schedule", arguments: ["workspace": wsPath], context: readOnly)
        x.check(failed(sched) == nil, "写入关着也能 open_schedule" + (failed(sched).map { "：\($0)" } ?? ""))
        let sid = (sched["structuredContent"] as? MCPObject)?["session_id"] as? String
        if let c = AppDelegate.shared?.readerWindowControllers.first(where: { $0.tabs.tab.id.uuidString == sid }), c !== x.c { x.dismiss(c) }
        x.check(x.c.tabs.tab.content == .pdf(documentID: x.docId), "日程开在别的标签里，PDF 那个标签没被换掉")
    }

    /// 全部只读工具真调一遍、按声明的 outputSchema 校验（清理方案 T8 / P0-11 扩展；替代要开着 App 和 MCP 服务的
    /// `spike/mcp-schema-audit.py`）。🔴 严格校验的客户端（Kimi）多一个没声明的键就判整次调用失败。
    /// 每个只读工具要么调成功并校验过，要么在 `skipped` 里写明为什么调不了；新加的只读工具没进这两处，这里就报出来。
    static func readSchemas(_ x: SelfTestContext) async throws {
        let catalog = x.app.mcp.catalog
        let ctx = MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: true)
        let wsPath = x.ws.folder?.path ?? ""
        func call(_ name: String, _ a: MCPObject = [:]) async throws -> MCPObject {
            try await catalog.call(name: name, arguments: a.merging(["workspace": wsPath]) { l, _ in l }, context: ctx)
        }
        func sc(_ r: MCPObject) -> MCPObject { (r["structuredContent"] as? MCPObject) ?? [:] }

        // 备料：经写入工具建（顺带走一遍写入路径）
        _ = try await call("create_markdown", ["title": "自测-MCP-读", "text": "# 标题\n正文 [[自测-MCP-读]]\n第三行"])
        let mem = sc(try await call("save_memory", ["content": "自测-MCP 的一条记忆"]))["id"] as? String ?? ""
        let ctxId = sc(try await call("save_agent_context", ["title": "自测-MCP", "summary": "交接摘要"]))["id"] as? String ?? ""
        _ = try await call("add_schedule_items", ["items": [["title": "自测-MCP 日程", "day": ScheduleDay.today()]]])
        _ = try await call("add_reviews", ["document_id": x.docId, "items": [["page": 1, "tag": "自测", "remark": "回顾"]]])
        let web = sc(try await call("create_web_page", ["title": "自测-MCP-网页", "files": [["path": "index.html", "content": "<p>自测</p>"]],
                                                         "open": false]))["id"] as? String ?? ""
        let input = ExerciseInput(page: 1, type: "single", number: "9", section: nil, stem: "自测 1 + 1 = ?",
                                  options: [(key: "A", text: "2"), (key: "B", text: "3")], answer: "A", answerSource: "book",
                                  explanation: nil, region: nil, figure: nil)
        let draft = try ExerciseImport.validate(input, seq: 900).get()
        _ = try x.ws.importExercises(documentId: x.docId, [draft], source: "selftest")
        let exId = x.ws.exercises(in: .document(x.docId)).first { $0.number == "9" }?.id ?? ""
        // 先错后对：list_exercises 的 first_attempt / last_attempt 要分得出（2026-12-12）
        _ = try x.ws.recordExerciseAttempt(id: exId, kind: .single, response: ExerciseResponse(keys: ["B"]), correct: false, elapsedMs: 5)
        _ = try x.ws.recordExerciseAttempt(id: exId, kind: .single, response: ExerciseResponse(keys: ["A"]), correct: true, elapsedMs: 5)
        let board = try x.ws.createBoard(title: "自测-MCP-读画板")
        let st = InkStroke(page: 0, color: .defaultInk, width: 2, type: .ballpoint,
                           points: (0..<20).map { InkPoint(10 + Double($0) * 4, 10 + Double($0) * 3, 0.5) }, padId: board.id)
        _ = try x.ws.saveBoardStrokes(boardId: board.id, upserts: [(stroke: st, page: nil)], deletes: [])
        let noteRef = (sc(try await call("list_markdown_notes"))["notes"] as? [MCPObject])?.first { ($0["title"] as? String) == "自测-MCP-读" }?["ref"] as? String ?? ""

        let calls: [(String, MCPObject)] = [
            ("get_state", [:]), ("list_workspaces", [:]), ("list_documents", [:]), ("get_current_view", [:]),
            ("get_document", ["document_id": x.docId]), ("read_pages", ["document_id": x.docId, "pages": "1-2"]),
            ("search_text", ["document_id": x.docId, "query": "the"]), ("list_annotations", ["document_id": x.docId]),
            ("render_page", ["document_id": x.docId, "page": 1]), ("render_page", ["document_id": x.docId, "page": 1, "include_marks": true]),
            ("list_markdown_notes", [:]),
            ("read_markdown", ["note_ref": noteRef, "limit": 20]), ("read_markdown", ["note_ref": noteRef, "search": "正文"]),
            ("read_markdown", ["note_ref": noteRef, "outline": true]), ("markdown_links", ["note_ref": noteRef]),
            ("list_exercises", ["document_id": x.docId]), ("list_exercises", ["all_documents": true, "limit": 5]),
            ("list_exercises", ["document_id": x.docId, "fields": ["number", "answer", "first_attempt", "last_attempt"]]),
            ("list_markdown_notes", ["fields": ["title"]]),
            ("render_exercise", ["exercise_id": exId]), ("render_exercise", ["exercise_id": exId, "region": [0.1, 0.1, 0.5, 0.3]]),
            ("list_exercise_attempts", ["limit": 5]), ("list_exercise_attempts", ["ungraded_only": true, "limit": 5]),
            ("list_exercise_attempts", ["wrong_only": true, "since": "2000-01-01", "until": "2999-01-01", "limit": 5]),
            ("list_boards", [:]), ("render_board", ["board_id": board.id.uuidString]),
            ("search", ["query": "自测", "wait": 5]), ("links", ["document_id": x.docId]),
            ("list_memories", [:]), ("list_agent_contexts", [:]), ("read_agent_context", ["id": ctxId]),
            ("list_conversations", [:]),
            ("list_schedule", [:]), ("list_reviews", [:]), ("workspace_stats", [:]),
            ("list_web_pages", [:]), ("read_web_page", ["web_id": web]), ("read_web_page_data", ["web_id": web]),
            ("get_anim_reference", [:]), ("get_graph_reference", [:]),
            ("get_skill", [:]), ("get_skill", ["topic": "markdown"]), ("get_skill", ["topic": "links"]),
        ]
        /// 调不了的只读工具与原因（新加的工具要么进上面的清单，要么写进这里）。
        let skipped: [String: String] = [
            "render_exercise_answer": "要先在题的草稿纸上写：自测 exerciseScratch 真调",
            "read_conversation": "要有 Agent 面板的对话记录",
            "render_anim": "要一段合法的 anim 源码：自测 mcpRenders 真调",
            "render_graph": "要一段合法的 grapher 源码，另有 grapher 测试",
        ]
        var checked = Set<String>()
        for (name, args) in calls {
            guard let tool = catalog.tools.first(where: { $0.name == name }) else { x.check(false, "\(name) 不在工具表里（改名了？）"); continue }
            let r = try await call(name, args)
            if r["isError"] as? Bool == true {
                x.check(false, "\(name) 调用出错：\(((r["content"] as? [MCPObject])?.first?["text"] as? String ?? "").prefix(120))")
                continue
            }
            guard let schema = tool.listing()["outputSchema"] as? MCPObject else { checked.insert(name); continue }
            let e = MCPSchemaCheck.errors(sc(r), against: schema)
            x.check(e.isEmpty && r["structuredContent"] != nil, "\(name)\(args.isEmpty ? "" : " \(args.keys.sorted().joined(separator: ","))") 符合 outputSchema"
                    + (e.isEmpty ? "" : "：" + e.prefix(4).joined(separator: "；")))
            checked.insert(name)
        }
        // 新参数的效果（2026-12-12）：fields 只留点名的；第一次错、最近一次对；只看错的；按区域裁
        let picked = (sc(try await call("list_exercises", ["document_id": x.docId, "fields": ["number", "first_attempt", "last_attempt"]]))["exercises"]
                      as? [MCPObject])?.first { $0["id"] as? String == exId }
        x.check(Set(picked?.keys.map { $0 } ?? []) == ["id", "number", "first_attempt", "last_attempt"], "fields 只回点名的 + id（得到 \(picked?.keys.sorted() ?? [])）")
        x.check((picked?["first_attempt"] as? MCPObject)?["correct"] as? Bool == false && (picked?["last_attempt"] as? MCPObject)?["correct"] as? Bool == true,
                "先错后对：first_attempt 错、last_attempt 对")
        let wrongs = (sc(try await call("list_exercise_attempts", ["exercise_ids": [exId], "wrong_only": true]))["attempts"] as? [MCPObject]) ?? []
        x.check(wrongs.count == 1 && wrongs.first?["correct"] as? Bool == false, "wrong_only 只列错的那次（得到 \(wrongs.count) 条）")
        let future = sc(try await call("list_exercise_attempts", ["exercise_ids": [exId], "since": "2999-01-01"]))["total"] as? Int
        x.check(future == 0, "since 在以后：没有")
        let zoom = try await call("render_exercise", ["exercise_id": exId, "region": [0.1, 0.1, 0.5, 0.3]])
        let full = try await call("render_exercise", ["exercise_id": exId, "width": 1400])
        func px(_ r: MCPObject) -> (Int, Int) { (sc(r)["width"] as? Int ?? 0, sc(r)["height"] as? Int ?? 0) }
        x.check(sc(zoom)["cropped"] as? Bool == true && px(zoom).1 < px(full).1, "region 只出那一块（\(px(zoom)) vs 整页 \(px(full))）")
        x.check((((full["content"] as? [MCPObject]) ?? []).compactMap { $0["text"] as? String }.joined()).contains("region"), "没框的题：结果里提示可以用 region 放大")
        do {
            _ = try await call("list_exercises", ["document_id": x.docId, "fields": ["numbr"]])
            x.check(false, "fields 点了没有的字段：应报参数错")
        } catch let e as MCPInvalidParams {
            x.check(e.message.contains("numbr") && e.message.contains("first_attempt"), "fields 点错：说哪个不对、能点哪些")
        }
        let reads = Set(catalog.tools.filter { $0.tier == .read }.map(\.name))
        let missing = reads.subtracting(checked).subtracting(skipped.keys)
        x.check(missing.isEmpty, "每个只读工具都校验过或写明了跳过原因" + (missing.isEmpty ? "" : "：缺 \(missing.sorted().joined(separator: ", "))"))
        _ = mem
    }
}
#endif
