import Foundation
import UniCore

/// 从本机文件 / 目录批量导入（2026-12-21 用户要，`MCP-PLAN.md §41`）：Agent 手里的资料已经在磁盘上（一个科目的笔记目录、
/// 网页目录、题库 JSON），不必把两三万字的正文、几百道题塞进对话里一遍遍传。
/// - `import_markdown`：整个目录复制进笔记源，子目录原样保留；同名文件默认留着不动、可选覆盖；
/// - `add_note_source`：把本机目录挂成笔记源（引用，不复制，同界面「引用笔记目录…」）；
/// - `import_materials`：一个清单文件写明笔记目录、网页目录、题库文件，一次导进一个工作区。
/// 同组相关的：`create_markdown` 的 `source_path` / `overwrite`、`import_exercises` 的 `file`、`create_web_page` 的 `overwrite`。
extension MCPTools {

    static func registerImports(into server: MCPServer) {
        let c = server.catalog
        c.register(importMarkdownTool())
        c.register(addNoteSourceTool())
        c.register(importMaterialsTool())
    }

    /// `import_markdown` 的结果（`import_materials` 的 notes 每项也是它，再加 path / status / error）。
    static var markdownImportProperties: [String: MCPObject] {
        [
            "source": MCPSchema.string("note source the notes went into"),
            "folder": MCPSchema.string("folder they went into, relative to the source root (\"\" = the root)"),
            "merged": MCPSchema.boolean("the folder already existed and the files were merged into it"),
            "notes": MCPSchema.integer("Markdown notes copied (new or replaced)"),
            "files": MCPSchema.integer("files copied in all (notes, images, other attachments)"),
            "unchanged": MCPSchema.integer("files that were already there with the same content (left alone)"),
            "replaced_count": MCPSchema.integer("files whose old copy went to the Trash and were replaced (overwrite)"),
            "replaced": MCPSchema.array(of: MCPSchema.string("path inside folder"), "replaced files (first \(MCPFacade.importListMax))"),
            "skipped_count": MCPSchema.integer("files that differ from the ones already there and were left alone (no overwrite)"),
            "skipped": MCPSchema.array(of: MCPSchema.string("path inside folder"), "those files (first \(MCPFacade.importListMax))"),
            "failed": MCPSchema.array(of: MCPSchema.object(["path": MCPSchema.string("path inside folder"),
                                                            "reason": MCPSchema.string("why")]), "files that could not be copied"),
            "external_images": MCPSchema.integer("images from elsewhere in the Obsidian vault copied along, keeping their vault paths"),
            "missing_images": MCPSchema.array(of: MCPSchema.string("image"), "images the notes embed that were found nowhere"),
            "unresolved_links": MCPSchema.array(of: MCPSchema.string("name"), "[[links]] in the imported notes that point at no note"),
        ]
    }

    static func importMarkdownTool() -> MCPTool {
        MCPTool(
            name: "import_markdown",
            title: "Import a folder of Markdown notes",
            description: "Copy a local folder of Markdown notes into the workspace in one step — every .md file with its images and attachments, subfolders kept as they are, nothing in the text changed (so [[links]] keep working). Use it instead of create_markdown note by note when the notes are already files on this Mac. By default the folder lands in the workspace's Notes folder under its own name (merged into a folder of that name if there is one). A note or file that already exists with different content is left alone and listed under skipped, unless overwrite is true: then the old copy goes to the system Trash and the new one replaces it (open editors show the new text). Files with the same content are never touched. The original folder is not changed. To keep editing the notes where they are instead of copying them, use add_note_source. Import only when the user asks.",
            inputSchema: MCPSchema.object([
                "folder": MCPSchema.string("Absolute path of the local folder to import."),
                "into": MCPSchema.string("Folder inside the note source to put the notes in, relative to its root, e.g. \"13009/笔记\" (created if missing, merged if it exists); \"/\" = straight into the root. Default: the imported folder's own name."),
                "source": MCPSchema.string("Note source id or name from list_markdown_notes sources. Default: the workspace's built-in Notes folder."),
                "overwrite": MCPSchema.boolean("Replace notes and files that already exist with different content (old copies go to the system Trash first). Default: leave them and list them under skipped.", default: false),
                "workspace": MCPSchema.string("Workspace (its .unrd path or its name). Default: the key window's workspace."),
            ], required: ["folder"]),
            outputSchema: MCPSchema.object(markdownImportProperties),
            tier: .write
        ) { _, args in
            let url = try MCPImportFiles.resolve(try args.requiredString("folder"), base: nil, what: "folder")
            let into = try args.string("into"), source = try args.string("source"), ws = try args.string("workspace")
            let overwrite = try args.bool("overwrite", default: false)
            let r = try await MainActor.run {
                try MCPFacade.shared.importMarkdownFolder(url, source: source, folder: into, overwrite: overwrite, workspacePath: ws)
            }
            return MCPToolResult(text: markdownImportSummary(r, from: url.path), structured: r)
        }
    }

    /// 一段话的导入结果（`import_markdown` / `import_materials` 共用）。
    static func markdownImportSummary(_ r: MCPObject, from path: String) -> String {
        let folder = (r["folder"] as? String).map { $0.isEmpty ? "" : "/" + $0 } ?? ""
        var lines = ["Imported \(path) into \(r["source"] ?? "")\(folder)\((r["merged"] as? Bool) == true ? " (merged into the existing folder)" : ""): "
                     + "\(r["notes"] ?? 0) note(s), \(r["files"] ?? 0) file(s) copied; \(r["unchanged"] ?? 0) already the same, "
                     + "\(r["replaced_count"] ?? 0) replaced, \(r["skipped_count"] ?? 0) left alone (different, no overwrite)."]
        func list(_ key: String, _ head: String) {
            guard let a = r[key] as? [String], !a.isEmpty else { return }
            lines.append(head + a.prefix(20).joined(separator: ", ") + (a.count > 20 ? " …" : ""))
        }
        list("skipped", "Left alone (pass overwrite: true to replace): ")
        list("replaced", "Replaced (old copies in the Trash): ")
        for f in ((r["failed"] as? [MCPObject]) ?? []).prefix(20) { lines.append("Failed: \(f["path"] ?? "") — \(f["reason"] ?? "")") }
        list("missing_images", "Images found nowhere: ")
        list("unresolved_links", "[[links]] that point at no note: ")
        return lines.joined(separator: "\n")
    }

    static func addNoteSourceTool() -> MCPTool {
        MCPTool(
            name: "add_note_source",
            title: "Reference a local folder of notes",
            description: "Add a local folder (e.g. a subject's notes folder, or an Obsidian vault) to the workspace as a note source, the same as Reference Notes Folder in UniReader: nothing is copied — UniReader reads and edits the .md files where they are, and changes made to them outside UniReader show up right away. Its notes appear in list_markdown_notes under this source. Referencing a folder that is already a source changes nothing and returns it. To copy notes into the workspace instead, use import_markdown. Add sources only when the user asks.",
            inputSchema: MCPSchema.object([
                "path": MCPSchema.string("Absolute path of the local folder."),
                "name": MCPSchema.string("Name shown in the sidebar (default: the folder's name). Only used when the folder is newly added."),
                "workspace": MCPSchema.string("Workspace (its .unrd path or its name). Default: the key window's workspace."),
            ], required: ["path"]),
            outputSchema: MCPSchema.object([
                "id": MCPSchema.string("note source id (use as source in the Markdown tools)"),
                "name": MCPSchema.string("source name"),
                "path": MCPSchema.string("the folder"),
                "added": MCPSchema.boolean("false when the folder already was a note source"),
                "notes": MCPSchema.integer("Markdown notes in it"),
            ]),
            tier: .write
        ) { _, args in
            let url = try MCPImportFiles.resolve(try args.requiredString("path"), base: nil, what: "path")
            let name = try args.string("name"), ws = try args.string("workspace")
            let r = try await MainActor.run { try MCPFacade.shared.addNoteSource(url, name: name, workspacePath: ws) }
            let head = (r["added"] as? Bool) == true ? "Added the note source" : "Already a note source:"
            return MCPToolResult(text: "\(head) “\(r["name"] ?? "")” (id \(r["id"] ?? ""), \(r["notes"] ?? 0) notes) at \(r["path"] ?? "")",
                                 structured: r)
        }
    }
}
