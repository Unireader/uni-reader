import Foundation
import UniCore

/// `import_materials`：一个清单文件写明笔记目录、网页目录、题库文件，一次导进一个工作区（2026-12-21 用户要，`MCP-PLAN.md §41`）。
/// 清单格式的解析在 `UniCore/MCP/MCPImportFiles.swift`（`ImportManifest`）；每一项走的是单项工具的同一条路
/// （`import_markdown` / `create_web_page` 的文件夹导入 / `import_exercises` 的 `file`）。某一项失败不影响别的，结果里逐项报。
/// 重跑同一份清单是安全的：笔记内容一样的不动、网页按标题认出已有的那份、题目按题号 / 题干认出已有的那道。
extension MCPTools {

    static func importMaterialsTool() -> MCPTool {
        let status = MCPSchema.string("imported / failed for notes and exercises; created / replaced / unchanged / skipped / failed for web pages")
        let error = MCPSchema.string("why it failed")
        let path = MCPSchema.string("the local folder or file")
        var noteItem = markdownImportProperties
        noteItem["path"] = path
        noteItem["status"] = status
        noteItem["error"] = error
        return MCPTool(
            name: "import_materials",
            title: "Import a set of materials from a manifest",
            description: """
            Import a whole set of study materials into one workspace in one call, from a JSON manifest file on this Mac that \
            lists folders of Markdown notes, folders of web pages (HTML lessons) and JSON files of exercises. Each part works \
            like its own tool: notes like import_markdown, web pages like create_web_page with folder, exercises like \
            import_exercises with file. Parts run in that order; one failing does not stop the others, and the result reports \
            every part. Running the same manifest again is safe: notes with the same content are left alone, a web page with \
            the same title is skipped (or re-imported with overwrite), and exercises already imported are updated, not copied. \
            Manifest (paths absolute or relative to the manifest's folder; each list entry is a path string or an object):
            {"workspace": "name or .unrd path (optional)", "overwrite": false,
             "notes": ["笔记", {"folder": "讲义", "into": "13009/讲义", "source": "Notes", "overwrite": true}],
             "web_pages": ["网页/第一课", {"folder": "网页", "each_subfolder": true}, {"folder": "课件", "title": "…", "start_page": "a.html"}],
             "exercises": ["题库/第一章.json", {"file": "题库/真题.json", "group": "真题", "document_id": "…", "chapters": "none"}]}
            overwrite (top level = default for every entry; an entry's own wins): notes — replace notes whose content differs \
            (old copies go to the system Trash); web pages — re-import into the page with the same title instead of skipping it. \
            each_subfolder: every subfolder is its own web page. An exercises file has the import_exercises format (an array, \
            or {exercises, passages, group, document_id, chapters}); the entry's group / document_id / chapters win over the file's. \
            Import only when the user asks.
            """,
            inputSchema: MCPSchema.object([
                "manifest": MCPSchema.string("Absolute path of the manifest JSON file."),
                "workspace": MCPSchema.string("Workspace (its .unrd path or its name). Wins over the manifest's workspace. Default: the manifest's, else the key window's workspace."),
            ], required: ["manifest"]),
            outputSchema: MCPSchema.object([
                "workspace": MCPSchema.string("workspace imported into"),
                "failed": MCPSchema.integer("entries that failed (notes, web pages and exercise files together)"),
                "notes": MCPSchema.array(of: MCPSchema.object(noteItem), "one per notes entry"),
                "web_pages": MCPSchema.array(of: MCPSchema.object([
                    "path": path, "status": status, "error": error,
                    "id": MCPSchema.string("web page id"), "title": MCPSchema.string("title"),
                    "start_page": MCPSchema.string("start page"), "files": MCPSchema.integer("number of files"),
                    "bytes": MCPSchema.integer("total size"), "missing_files": MCPSchema.integer("files not on this Mac yet"),
                    "updated_at": MCPSchema.string("last change (ISO 8601)"),
                ]), "one per web page (each_subfolder gives one per subfolder)"),
                "exercises": MCPSchema.array(of: MCPSchema.object([
                    "path": path, "status": status, "error": error,
                    "title": MCPSchema.string("document title, or the group name"),
                    "document_id": MCPSchema.string("document (absent when saved into a group)"),
                    "group": MCPSchema.string("group (only for questions not tied to a PDF)"),
                    "created": MCPSchema.integer("new questions"), "updated": MCPSchema.integer("questions updated"),
                    "rejected": MCPSchema.integer("questions not saved"),
                    "rejected_items": MCPSchema.array(of: MCPSchema.object([
                        "index": MCPSchema.integer("position in the file's exercises, 0-based"),
                        "reason": MCPSchema.string("why it was rejected"),
                    ]), "the questions not saved"),
                ]), "one per exercises file"),
            ]),
            tier: .write
        ) { ctx, args in
            let url = try MCPImportFiles.resolve(try args.requiredString("manifest"), base: nil, what: "manifest")
            let m = try ImportManifest.parse(try MCPImportFiles.readJSON(url, what: "manifest"), base: url.deletingLastPathComponent())
            // 先认准工作区（用它的路径往下传）：导到一半用户切了窗口，也都进同一个
            let wsArg = try args.string("workspace") ?? m.workspace
            let (wsName, wsPath) = try await MainActor.run {
                let ws = try MCPFacade.shared.manager(workspacePath: wsArg)
                return (ws.name, ws.folder?.path)
            }
            let notes = await importManifestNotes(m.notes, workspacePath: wsPath)
            let web = await importManifestWebPages(m.webPages, workspacePath: wsPath)
            let ex = await importManifestExercises(m.exercises, workspacePath: wsPath, client: ctx.clientName)
            let failed = (notes + web + ex).filter { $0["status"] as? String == "failed" }.count
            let o: MCPObject = ["workspace": wsName, "failed": failed, "notes": notes, "web_pages": web, "exercises": ex]
            return MCPToolResult(text: materialsSummary(o), structured: o)
        }
    }

    // MARK: - 各部分

    private static func importManifestNotes(_ list: [ImportManifest.Notes], workspacePath: String?) async -> [MCPObject] {
        var out: [MCPObject] = []
        for n in list {
            do {
                var r = try await MainActor.run {
                    try MCPFacade.shared.importMarkdownFolder(n.folder, source: n.source, folder: n.into,
                                                              overwrite: n.overwrite, workspacePath: workspacePath)
                }
                r["path"] = n.folder.path
                r["status"] = "imported"
                out.append(r)
            } catch {
                out.append(["path": n.folder.path, "status": "failed", "error": errorText(error)])
            }
        }
        return out
    }

    private static func importManifestWebPages(_ list: [ImportManifest.WebPages], workspacePath: String?) async -> [MCPObject] {
        var out: [MCPObject] = []
        for w in list {
            var folders = [w.folder]
            if w.eachSubfolder {
                folders = subfolders(of: w.folder)
                guard !folders.isEmpty else {
                    out.append(["path": w.folder.path, "status": "failed", "error": "no subfolders in \(w.folder.path)"])
                    continue
                }
            }
            for f in folders {
                do {
                    var r = try await MCPFacade.shared.importWebPageFolder(f, title: w.title, entry: w.startPage,
                                                                           sameTitle: w.overwrite ? .replace : .skip,
                                                                           workspacePath: workspacePath)
                    r["path"] = f.path
                    out.append(r)
                } catch {
                    out.append(["path": f.path, "status": "failed", "error": errorText(error)])
                }
            }
        }
        return out
    }

    private static func importManifestExercises(_ list: [ImportManifest.Exercises], workspacePath: String?,
                                                client: String) async -> [MCPObject] {
        var out: [MCPObject] = []
        for e in list {
            do {
                var call: MCPObject = [:]
                if let workspacePath { call["workspace"] = workspacePath }
                if let g = e.group { call["group"] = g }
                if let d = e.documentId { call["document_id"] = d }
                if let c = e.chapters { call["chapters"] = c }
                let json = try MCPImportFiles.readJSON(e.file, what: "exercises file")
                let merged = try MCPImportFiles.exerciseArguments(fileJSON: json, call: call, file: e.file.path)
                let r = try await runExerciseImport(MCPArgs(merged), client: client).result
                var o: MCPObject = ["path": e.file.path, "status": "imported"]
                for k in ["title", "document_id", "group", "created", "updated", "rejected"] { o[k] = r[k] }
                o["rejected_items"] = ((r["results"] as? [MCPObject]) ?? []).filter { $0["status"] as? String == "rejected" }
                    .map { ["index": $0["index"] ?? 0, "reason": $0["reason"] ?? ""] as MCPObject }
                out.append(o)
            } catch {
                out.append(["path": e.file.path, "status": "failed", "error": errorText(error)])
            }
        }
        return out
    }

    // MARK: - 小工具

    /// 一级子目录（不含隐藏的），按 Finder 的顺序。
    private static func subfolders(of url: URL) -> [URL] {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: url.path)) ?? []
        return names.filter { !$0.hasPrefix(".") && NoteRoot.directoryExists(url.appendingPathComponent($0).path) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { url.appendingPathComponent($0) }
    }

    static func errorText(_ error: Error) -> String {
        switch error {
        case let e as MCPToolError: return e.message
        case let e as MCPInvalidParams: return e.message
        default: return error.localizedDescription
        }
    }

    private static func materialsSummary(_ o: MCPObject) -> String {
        var lines = ["Imported materials into “\(o["workspace"] ?? "")”\((o["failed"] as? Int ?? 0) > 0 ? " — \(o["failed"] ?? 0) entr(ies) failed" : "")."]
        for r in (o["notes"] as? [MCPObject]) ?? [] {
            if r["status"] as? String == "failed" { lines.append("Notes \(r["path"] ?? ""): FAILED — \(r["error"] ?? "")"); continue }
            lines.append("Notes " + markdownImportSummary(r, from: r["path"] as? String ?? "").replacingOccurrences(of: "\n", with: "\n  "))
        }
        for r in (o["web_pages"] as? [MCPObject]) ?? [] {
            let s = r["status"] as? String ?? ""
            lines.append(s == "failed" ? "Web page \(r["path"] ?? ""): FAILED — \(r["error"] ?? "")"
                         : "Web page \(r["path"] ?? ""): \(s) “\(r["title"] ?? "")” (id \(r["id"] ?? ""), \(r["files"] ?? 0) files)"
                           + (s == "skipped" ? " — a page with this title exists; set overwrite to re-import it" : ""))
        }
        for r in (o["exercises"] as? [MCPObject]) ?? [] {
            if r["status"] as? String == "failed" { lines.append("Exercises \(r["path"] ?? ""): FAILED — \(r["error"] ?? "")"); continue }
            lines.append("Exercises \(r["path"] ?? ""): " + exerciseImportSummary(r, intoGroup: r["group"] != nil))
            for x in ((r["rejected_items"] as? [MCPObject]) ?? []).prefix(30) {
                lines.append("  - #\(x["index"] ?? "") rejected: \(x["reason"] ?? "")")
            }
        }
        return lines.joined(separator: "\n")
    }
}
