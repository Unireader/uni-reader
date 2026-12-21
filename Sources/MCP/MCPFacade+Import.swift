import Foundation
import UniCore
import UniStore

/// 从本机文件 / 目录批量导入（2026-12-21 用户要，`MCP-PLAN.md §41`）：`import_markdown`、`create_markdown` 的 `overwrite`、
/// `add_note_source`、网页按标题覆盖 / 跳过。路径、读文件、清单解析这些纯逻辑在 `UniCore/MCP/MCPImportFiles.swift`。
/// 覆盖一律「旧的先进系统废纸篓再写新的」（红线 11，同界面「导入笔记目录…」合并时的规矩）。
extension MCPFacade {

    /// 回话里的路径清单最多列几条（总数另给）。
    static let importListMax = 200

    /// 笔记源：id 或名字；没给 = 工作区内建的 Notes。
    func noteSourceOrDefault(_ ws: WorkspaceManager, _ source: String?) throws -> NoteRoot {
        if let source, !source.isEmpty { return try noteSource(ws, named: source) }
        guard let s = ws.noteSource(id: NoteRoot.workspaceID) else { throw MCPToolError("this workspace has no Notes folder") }
        return s
    }

    // MARK: - import_markdown

    /// 把本机一个目录复制进笔记源（子目录原样保留）。`folder`：落点（相对源根），nil = 源根下用目录自己的名字，"/" 或 "" = 源根。
    /// 覆盖了的笔记如果开着：先存盘（进废纸篓的旧文件含用户最后打的字），复制完把新正文推给编辑器（不等文件事件）。
    func importMarkdownFolder(_ url: URL, source: String?, folder: String?, overwrite: Bool, workspacePath: String?) throws -> MCPObject {
        let ws = try manager(workspacePath: workspacePath)
        let src = try noteSourceOrDefault(ws, source)
        if overwrite { MarkdownDocView.flushEditors(inSource: src.id, in: ws) }
        let r: WorkspaceManager.MarkdownImportReport
        do { r = try ws.importMarkdown(from: url, sourceID: src.id, folder: folder == "/" ? "" : folder, overwrite: overwrite) }
        catch { throw MCPToolError("could not import \(url.path): \(error.localizedDescription)") }
        let prefix = r.folderName.isEmpty ? "" : r.folderName + "/"
        for rel in r.replaced where MarkdownImport.isMarkdown(URL(fileURLWithPath: rel)) {
            let ref = NoteRef(sourceID: src.id, relPath: prefix + rel)
            guard let text = ws.noteBody(ref) else { continue }
            for e in MarkdownDocView.editors(showing: ref, in: ws) { e.applySavedText(text) }
        }
        let cap = Self.importListMax
        return ["source": src.name, "folder": r.folderName, "merged": r.merged,
                "notes": r.notes, "files": r.files, "unchanged": r.unchanged,
                "replaced_count": r.replaced.count, "replaced": Array(r.replaced.prefix(cap)),
                "skipped_count": r.skipped.count, "skipped": Array(r.skipped.prefix(cap)),
                "failed": r.failed.prefix(cap).map { ["path": $0.path, "reason": $0.reason] as MCPObject },
                "external_images": r.externalImages, "missing_images": Array(r.missingImages.prefix(cap)),
                "unresolved_links": Array(r.unresolved.prefix(cap))]
    }

    /// `create_markdown` 带 `overwrite` 且这个位置已有同名笔记：整篇换掉（内容一样就不动）。返回 "replaced" / "unchanged"。
    func overwriteMarkdown(_ ws: WorkspaceManager, _ ref: NoteRef, text: String) throws -> String {
        let (current, editors) = try markdownForWrite(ws, ref, expectedRevision: nil)
        guard current != text else { return "unchanged" }
        MarkdownDocView.flushEditors(showing: ref, in: ws)
        do { try ws.replaceNoteBody(ref, text: text) } catch {
            throw MCPToolError("failed to replace the Markdown note: \(error.localizedDescription)")
        }
        for e in editors { e.applySavedText(text) }
        return "replaced"
    }

    // MARK: - add_note_source

    /// 引用一个本机目录作笔记源（同界面「引用笔记目录…」：不复制、就地读写，外面改了 UniReader 里马上看到）。
    func addNoteSource(_ url: URL, name: String?, workspacePath: String?) throws -> MCPObject {
        let ws = try manager(workspacePath: workspacePath)
        guard NoteRoot.directoryExists(url.path) else { throw MCPToolError("not a folder: \(url.path)") }
        let path = url.standardizedFileURL.path
        let before = ws.referencedNoteSources.first { $0.paths.contains(path) }
        guard let added = before ?? ws.addReferencedNotesFolder(url) else {
            throw MCPToolError("\(path) is inside this workspace; its notes are already here (the Notes folder)")
        }
        if before == nil, let name = name?.trimmed.nonEmpty { ws.renameReferencedNotesFolder(id: added.id, name: name) }
        let src = ws.noteSource(id: added.id) ?? added
        return ["id": src.id, "name": src.name, "path": path, "added": before == nil,
                "notes": ws.allNotes.filter { $0.ref.sourceID == src.id }.count]
    }

    // MARK: - 网页：同名的怎么办

    enum WebSameTitle { case keepBoth, replace, skip }

    /// 导入一个网页文件夹。`sameTitle`：已有同标题的网页时——`.keepBoth` 照旧另建一份（`create_web_page` 默认），
    /// `.replace` 导进那一份（id 和页面存的数据都留着，同界面「重新导入」），`.skip` 不动它。
    /// 结果 = `webPageSummary` + `status`（created / replaced / unchanged / skipped）。
    func importWebPageFolder(_ url: URL, title: String?, entry: String?, sameTitle: WebSameTitle,
                             workspacePath: String?) async throws -> MCPObject {
        let ws = try manager(workspacePath: workspacePath)
        var old: LibWebDoc?
        if sameTitle != .keepBoth {
            let name = title?.trimmed.nonEmpty ?? ws.webTitleForImport(url)
            old = ws.webDocs.first { $0.title == name }
            if let old, sameTitle == .skip {
                var o = Self.webPageSummary(old)
                o["status"] = "skipped"
                return o
            }
        }
        let doc: LibWebDoc
        do { doc = try await ws.importWebFolder(url, replacing: old?.id) } catch {
            throw MCPToolError("could not import \(url.path): \(error.localizedDescription)")
        }
        if let title = title?.trimmed.nonEmpty { ws.renameWebDoc(id: doc.id, title: title) }
        if let entry = entry?.trimmed.nonEmpty { ws.setWebDocEntry(id: doc.id, entry: entry) }
        let now = ws.webDoc(id: doc.id) ?? doc
        var o = Self.webPageSummary(now)
        if let old {
            o["status"] = old.manifest == now.manifest && old.entry == now.entry && old.title == now.title ? "unchanged" : "replaced"
        } else {
            o["status"] = "created"
        }
        return o
    }
}
