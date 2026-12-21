#if DEBUG
import AppKit
import UniCore

/// 从本机文件 / 目录批量导入（`MCP-PLAN.md §41`，2026-12-21）。走真工具：
/// `import_markdown`（子目录保留、默认不覆盖、覆盖时开着的编辑区换成新正文、指定落点）、
/// `create_markdown` 的 `source_path` / `overwrite`、`add_note_source`、`import_exercises` 的 `file`（超过 50 题、逐题结果）、
/// `import_materials`（笔记 + 每个子目录一份网页 + 题库，重跑不重复），结果都对得上声明的 outputSchema。
@MainActor
enum MCPImportCases {
    static func imports(_ x: SelfTestContext) async throws {
        let ws = x.ws, fm = FileManager.default
        let ctx = MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: true)
        let wsPath = ws.folder?.path ?? ""
        func raw(_ name: String, _ a: MCPObject) async throws -> MCPObject {
            try await x.app.mcp.catalog.call(name: name, arguments: a.merging(["workspace": wsPath]) { l, _ in l }, context: ctx)
        }
        func failed(_ r: MCPObject) -> String? {
            r["isError"] as? Bool == true ? (((r["content"] as? [MCPObject])?.first?["text"] as? String) ?? "?") : nil
        }
        /// 被拒的原因：工具执行失败（`isError`）或参数不合法（抛 `MCPInvalidParams`，走 JSON-RPC 错误）都算。
        func rejection(_ name: String, _ a: MCPObject) async -> String? {
            do { return failed(try await raw(name, a)) } catch let e as MCPInvalidParams { return e.message } catch { return "\(error)" }
        }
        func call(_ name: String, _ a: MCPObject) async throws -> MCPObject {
            let r = try await raw(name, a)
            if let why = failed(r) { throw SelfTestFailure("\(name) 报错：\(why)") }
            return (r["structuredContent"] as? MCPObject) ?? [:]
        }
        func schemaOK(_ r: MCPObject, _ tool: MCPTool) -> String {
            guard let s = tool.outputSchema else { return "没有 outputSchema" }
            var v = r
            v.removeValue(forKey: "message")
            let e = MCPSchemaCheck.errors(v, against: s)
            return e.isEmpty ? "" : e.prefix(3).joined(separator: "；")
        }
        func write(_ text: String, _ url: URL) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        let tag = String(UUID().uuidString.prefix(4)).lowercased()
        let tmp = fm.temporaryDirectory.appendingPathComponent("自测导入\(tag)")
        var spawned: [ReaderWindowController] = []
        defer {
            for c in spawned { x.dismiss(c) }
            x.c.tabs.focusWindow()
            try? fm.removeItem(at: tmp)
        }

        // —— import_markdown：整个目录进 Notes/<目录名>，子目录、图片原样
        let src = tmp.appendingPathComponent("笔记\(tag)")
        let jia = "甲\(tag)", yi = "乙\(tag)"
        try write("# 甲\n见 [[\(yi)]]", src.appendingPathComponent("第一章/\(jia).md"))
        try write("# 乙", src.appendingPathComponent("\(yi).md"))
        try Data([1, 2, 3]).write(to: src.appendingPathComponent("第一章/图.png"))
        let r1 = try await call("import_markdown", ["folder": src.path])
        x.check(r1["folder"] as? String == "笔记\(tag)" && r1["notes"] as? Int == 2 && r1["files"] as? Int == 3,
                "import_markdown：2 篇 + 1 张图进 Notes/笔记\(tag)（得到 \(r1["notes"] ?? "-") / \(r1["files"] ?? "-")）")
        x.check(schemaOK(r1, MCPTools.importMarkdownTool()).isEmpty, "import_markdown 结果符合 outputSchema \(schemaOK(r1, MCPTools.importMarkdownTool()))")
        let refJia = NoteRef(sourceID: NoteRoot.workspaceID, relPath: "笔记\(tag)/第一章/\(jia).md")
        x.check(ws.allNotes.contains { $0.ref == refJia }, "子目录保留：笔记\(tag)/第一章/\(jia).md")

        // 开着它，外面改了源文件再导：默认不覆盖（列进 skipped、正文不变），overwrite 才换、编辑区跟着换
        guard let delegate = AppDelegate.shared, let c = delegate.spawnTab(after: x.c.tabs, select: true) else { throw SelfTestFailure("开不了标签") }
        spawned.append(c)
        c.tabs.tab.openMarkdown(refJia)
        var eds: [MarkdownDocView] = []
        _ = await x.wait(3) { eds = c.window.map(MarkdownDocView.selfTestEditors) ?? []; return !eds.isEmpty }
        try write("# 甲 新版\n见 [[\(yi)]]", src.appendingPathComponent("第一章/\(jia).md"))
        let r2 = try await call("import_markdown", ["folder": src.path])
        x.check((r2["skipped"] as? [String]) == ["第一章/\(jia).md"] && r2["files"] as? Int == 0 && r2["unchanged"] as? Int == 2,
                "再导不带 overwrite：改过的那篇留着、列进 skipped（得到 \(r2["skipped"] ?? "-")）")
        x.check(ws.noteBody(refJia) == "# 甲\n见 [[\(yi)]]", "不覆盖时正文没变")
        let r3 = try await call("import_markdown", ["folder": src.path, "overwrite": true])
        await x.sleep(0.3)
        x.check(r3["replaced_count"] as? Int == 1 && ws.noteBody(refJia)?.hasPrefix("# 甲 新版") == true, "overwrite：换成新版（旧的进废纸篓）")
        x.check(eds.first.map { $0.currentText.hasPrefix("# 甲 新版") } ?? false, "开着的编辑区显示新正文（\(eds.isEmpty ? "编辑区没出来" : "已换")）")

        // 指定落点（多级、不存在就建）
        let r4 = try await call("import_markdown", ["folder": src.path, "into": "自测落点\(tag)/深/层"])
        x.check(r4["folder"] as? String == "自测落点\(tag)/深/层" && ws.allNotes.contains { $0.ref.relPath == "自测落点\(tag)/深/层/\(yi).md" },
                "into：放进指定的多级目录")
        let bad = await rejection("import_markdown", ["folder": tmp.appendingPathComponent("没有这个目录").path])
        x.check(bad?.contains("not a folder") == true, "目录不在：报错说清楚（\(bad ?? "未报错")）")

        // —— create_markdown：source_path、overwrite
        let long = tmp.appendingPathComponent("长文\(tag).md")
        try write(String(repeating: "很长的一段正文。\n", count: 3000), long)
        let c1 = try await call("create_markdown", ["source_path": long.path])
        x.check(c1["title"] as? String == "长文\(tag)" && c1["status"] as? String == "created" && c1["characters"] as? Int == 27000,
                "source_path：标题取文件名、正文照搬（\(c1["characters"] ?? "-") 字）")
        let again = await rejection("create_markdown", ["source_path": long.path])
        x.check(again?.contains("already exists") == true, "同名再建不带 overwrite：照旧报已存在")
        try write("改过的短文", long)
        let c2 = try await call("create_markdown", ["source_path": long.path, "overwrite": true])
        let c3 = try await call("create_markdown", ["source_path": long.path, "overwrite": true])
        x.check(c2["status"] as? String == "replaced" && c2["ref"] as? String == c1["ref"] as? String && c3["status"] as? String == "unchanged",
                "overwrite：换掉同一篇（ref 不变），再来一次内容一样 = unchanged")
        let both = await rejection("create_markdown", ["source_path": long.path, "text": "x"])
        x.check(both?.contains("not both") == true, "text 与 source_path 只能给一个")

        // —— add_note_source：引用，不复制
        let ext = tmp.appendingPathComponent("外部笔记\(tag)")
        try write("外部的一篇", ext.appendingPathComponent("外\(tag).md"))
        let s1 = try await call("add_note_source", ["path": ext.path, "name": "自测外部\(tag)"])
        let s2 = try await call("add_note_source", ["path": ext.path])
        x.check(s1["added"] as? Bool == true && s1["name"] as? String == "自测外部\(tag)" && s1["notes"] as? Int == 1,
                "add_note_source：加上了、名字照给的、1 篇")
        x.check(s2["added"] as? Bool == false && s2["id"] as? String == s1["id"] as? String, "同一目录再加：不重复")
        x.check(!fm.fileExists(atPath: (ws.folder?.path ?? "") + "/Notes/外部笔记\(tag)"), "引用不复制进 Notes/")
        if let id = s1["id"] as? String { ws.removeReferencedNotesFolder(id: id) }

        // —— import_exercises 的 file：60 道（超过每次 50 题）+ 1 道坏的，逐题结果
        var qs: [MCPObject] = (1...60).map { ["number": "\($0)", "type": "subjective", "stem": "自测题库\(tag) 第 \($0) 题", "answer": "略", "answer_source": "agent"] }
        qs.append(["number": "61", "type": "single", "stem": "只有一个选项", "options": [["key": "A", "text": "唯一"]], "answer": "A", "answer_source": "agent"])
        let qfile = tmp.appendingPathComponent("题库/第一章.json")
        try fm.createDirectory(at: qfile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["group": "自测题库\(tag)", "exercises": qs]).write(to: qfile)
        let e1 = try await call("import_exercises", ["file": qfile.path])
        let res = (e1["results"] as? [MCPObject]) ?? []
        x.check(e1["created"] as? Int == 60 && e1["rejected"] as? Int == 1 && res.count == 61 && res.prefix(60).allSatisfy { $0["id"] is String },
                "file：60 道全存、坏的那道退回，61 条逐题结果（得到 \(e1["created"] ?? "-") / \(e1["rejected"] ?? "-") / \(res.count)）")
        x.check(schemaOK(e1, MCPTools.importExercisesTool()).isEmpty, "import_exercises 结果符合 outputSchema \(schemaOK(e1, MCPTools.importExercisesTool()))")
        let e2 = try await call("import_exercises", ["file": qfile.path])
        x.check(e2["created"] as? Int == 0 && e2["updated"] as? Int == 60, "同一文件再导：60 道都是更新、不重复")
        let e3 = await rejection("import_exercises", ["file": qfile.path, "exercises": [qs[0]]])
        x.check(e3?.contains("not both") == true, "exercises 与 file 只能给一个")
        let e4 = await rejection("import_exercises", ["exercises": qs.prefix(51).map { $0 as Any }, "group": "自测题库\(tag)"])
        x.check(e4?.contains("pass file") == true, "直接给超过 50 道：照旧拒绝，并提示改用 file")

        // —— import_materials：笔记 + 每个子目录一份网页 + 题库，重跑不重复
        let pack = tmp.appendingPathComponent("资料包")
        try write("# 讲义", pack.appendingPathComponent("讲义\(tag)/总论\(tag).md"))
        for (dir, title) in [("1课", "自测课一\(tag)"), ("2课", "自测课二\(tag)")] {
            try write("<html><head><title>\(title)</title></head><body>\(title)</body></html>", pack.appendingPathComponent("网页/\(dir)/index.html"))
        }
        try JSONSerialization.data(withJSONObject: [["number": "1", "type": "subjective", "stem": "资料包的题\(tag)"]])
            .write(to: pack.appendingPathComponent("题.json"))
        let manifest: MCPObject = ["notes": ["讲义\(tag)"], "web_pages": [["folder": "网页", "each_subfolder": true]],
                                   "exercises": [["file": "题.json", "group": "自测资料包\(tag)"]]]
        let mf = pack.appendingPathComponent("清单.json")
        try JSONSerialization.data(withJSONObject: manifest).write(to: mf)
        let m1 = try await call("import_materials", ["manifest": mf.path])
        let web1 = (m1["web_pages"] as? [MCPObject]) ?? []
        x.check(m1["failed"] as? Int == 0 && ((m1["notes"] as? [MCPObject])?.first?["notes"] as? Int) == 1
                && web1.map { $0["status"] as? String ?? "" } == ["created", "created"]
                && web1.map { $0["title"] as? String ?? "" } == ["自测课一\(tag)", "自测课二\(tag)"]
                && ((m1["exercises"] as? [MCPObject])?.first?["created"] as? Int) == 1,
                "import_materials：1 篇笔记、2 份网页、1 道题（网页 \(web1.map { $0["status"] ?? "-" })）")
        x.check(schemaOK(m1, MCPTools.importMaterialsTool()).isEmpty, "import_materials 结果符合 outputSchema \(schemaOK(m1, MCPTools.importMaterialsTool()))")
        let m2 = try await call("import_materials", ["manifest": mf.path])
        let web2 = (m2["web_pages"] as? [MCPObject]) ?? []
        x.check(web2.map { $0["status"] as? String ?? "" } == ["skipped", "skipped"] && web2.first?["id"] as? String == web1.first?["id"] as? String
                && ((m2["notes"] as? [MCPObject])?.first?["unchanged"] as? Int) == 1
                && ((m2["exercises"] as? [MCPObject])?.first?["updated"] as? Int) == 1
                && ws.webDocs.filter { $0.title.hasSuffix(tag) }.count == 2,
                "重跑同一份清单：网页跳过、笔记没动、题更新，没有多出来的（网页 \(web2.map { $0["status"] ?? "-" })）")
        var withOverwrite = manifest
        withOverwrite["overwrite"] = true
        try JSONSerialization.data(withJSONObject: withOverwrite).write(to: mf)
        let m3 = try await call("import_materials", ["manifest": mf.path])
        x.check(((m3["web_pages"] as? [MCPObject]) ?? []).map { $0["status"] as? String ?? "" } == ["unchanged", "unchanged"],
                "overwrite：导进同标题的那份，文件一样 = unchanged")
        try write("{\"notes\": [\"不存在的目录\"], \"exercises\": [\"题.json\"], \"exercise\": 1}", mf)
        let m4 = await rejection("import_materials", ["manifest": mf.path])
        x.check(m4?.contains("unknown key(s) exercise") == true, "清单里拼错的键：整份拒绝并指出来")

        // 收拾：网页、题进回收站；导进来的笔记目录删掉（临时工作区，别的用例按名字找笔记）
        let webIds = ws.webDocs.filter { $0.title.hasSuffix(tag) }.map(\.id)
        if !webIds.isEmpty { _ = try? await raw("delete_web_page", ["web_ids": webIds]) }
        let exIds = res.compactMap { $0["id"] as? String }
        if !exIds.isEmpty { _ = try? await raw("delete_exercises", ["ids": exIds]) }
        for dir in ["笔记\(tag)", "自测落点\(tag)", "讲义\(tag)"] {
            if let w = ws.folder?.appendingPathComponent("Notes/\(dir)") { try? fm.removeItem(at: w) }
        }
        if let u = ws.folder?.appendingPathComponent("Notes/长文\(tag).md") { try? fm.removeItem(at: u) }
        ws.refreshNotes()
    }
}
#endif
