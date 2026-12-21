import AppKit
import CryptoKit
import Foundation
import UniCore
import UniStore

/// Markdown 笔记的结构类操作（`MARKDOWN-NOTES-PLAN.md §15–16`）：改名 / 挪目录 / 换源、挪整个目录、删除、打开、查链接。
/// 正文读写（read / edit / update / create）还在 `MCPFacade.swift`。
///
/// 动了笔记位置的三件事都在这里按同一个顺序做：开着的编辑器先存盘 → 留一份改之前的 `[[…]]` 索引 → 动文件、重扫 →
/// 开着的标签 / 小窗 / 编辑器跟过去（`ReaderWindowController.noteMoved`）。改名 / 挪目录之后先联动改别的笔记里的链接
/// （`NoteRelink`，工具那一层调），剩下仍然断的交给 `MCPNoteScan` 在主线程外读正文认（删除只认断链）。
extension MCPFacade {

    /// 认断链要用的东西：改之前 / 之后两份索引、动了哪些笔记、全部笔记文件。读正文放到主线程外（红线：主线程只拼 DTO）。
    struct NoteScanInput {
        let before: NoteIndex
        let after: NoteIndex
        let moved: [NoteRef: NoteRef?]
        let files: [(ref: NoteRef, url: URL)]
        /// 联动改链接（`NoteRelink`）要用；只在主线程上碰。
        let workspace: WorkspaceManager
    }

    /// 源的 id 或名字（不分大小写）→ 源。
    func noteSource(_ ws: WorkspaceManager, named source: String) throws -> NoteRoot {
        guard let s = ws.noteSources.first(where: { $0.id == source })
                ?? ws.noteSources.first(where: { $0.name.caseInsensitiveCompare(source) == .orderedSame }) else {
            throw MCPToolError("note source '\(source)' not found; sources: "
                               + ws.noteSources.map { "\($0.name) (\($0.id))" }.joined(separator: ", "))
        }
        return s
    }

    private func allNoteFiles(_ ws: WorkspaceManager) -> [(ref: NoteRef, url: URL)] {
        ws.allNotes.compactMap { n in ws.noteURL(n.ref).map { (n.ref, $0) } }
    }

    /// 开着这几篇的编辑器先存盘；同一篇在几个编辑器里各有不同的未存输入 → 拒绝（不知道该留哪份）。
    private func flushBeforeMoving(_ ws: WorkspaceManager, _ refs: [NoteRef], verb: String) throws {
        for r in refs where liveMarkdown(ws, r).conflict {
            throw MCPToolError("“\(r.title)” is open in several editors with different unsaved edits; ask the user to resolve them before \(verb)")
        }
        for r in refs { MarkdownDocView.flushEditors(showing: r, in: ws) }
    }

    // MARK: - rename_markdown

    /// `rename_markdown`：改名 / 挪目录 / 换源（`MARKDOWN-NOTES-PLAN.md §15`）。`title` / `folder` / `source` 为 nil = 不变。
    func renameMarkdown(noteRef: String?, windowId: String?, workspacePath: String?,
                        title: String?, folder: String?, source: String?) throws -> (json: MCPObject, scan: NoteScanInput?) {
        let (ws, ref) = try markdownTarget(noteRef: noteRef, windowId: windowId, workspacePath: workspacePath)
        let toSource = try source.map { try noteSource(ws, named: $0).id }
        try flushBeforeMoving(ws, [ref], verb: "renaming")
        let before = ws.wiki.snapshot()
        let new: NoteRef
        do { new = try ws.moveNote(ref, title: title, folder: folder, toSource: toSource) }
        catch let e as WorkspaceManager.NoteAgentError { throw MCPToolError(e.message) }
        let changed = new != ref
        if changed { ReaderWindowController.noteMoved(from: ref, to: new, in: ws) }
        var o = markdownWriteResult(ws, new, liveMarkdown(ws, new).text ?? "")
        o["source"] = ws.noteSource(id: new.sourceID)?.name ?? new.sourceID
        o["relative_path"] = new.relPath
        o["old_ref"] = ref.key
        o["old_title"] = ref.title
        o["old_source"] = ws.noteSource(id: ref.sourceID)?.name ?? ref.sourceID
        o["old_relative_path"] = ref.relPath
        o["changed"] = changed
        let scan = changed ? NoteScanInput(before: before, after: ws.wiki.snapshot(), moved: [ref: new], files: allNoteFiles(ws), workspace: ws) : nil
        return (o, scan)
    }

    // MARK: - move_markdown_folder

    /// `move_markdown_folder`：给笔记目录改名 / 挪位置（`§16`）。`name` / `parent` 为 nil = 不变，`parent` 空串 = 源根。
    func moveMarkdownFolder(source: String?, folder: String, name: String?, parent: String?,
                            workspacePath: String?) throws -> (json: MCPObject, scan: NoteScanInput?) {
        let ws = try manager(workspacePath: workspacePath)
        let src: NoteRoot
        if let source, !source.isEmpty { src = try noteSource(ws, named: source) }
        else if let s = ws.noteSource(id: NoteRoot.workspaceID) { src = s }
        else { throw MCPToolError("this workspace has no Notes folder") }
        let prefix = folder.split(separator: "/").map(String.init).filter { !$0.isEmpty }.joined(separator: "/") + "/"
        let inside = ws.allNotes.filter { $0.ref.sourceID == src.id && $0.ref.relPath.hasPrefix(prefix) }.map(\.ref)
        try flushBeforeMoving(ws, inside, verb: "moving the folder")
        let before = ws.wiki.snapshot()
        let r: (folder: String, moves: [(from: NoteRef, to: NoteRef)])
        do { r = try ws.moveNoteFolder(sourceID: src.id, folder: folder, name: name, parent: parent) }
        catch let e as WorkspaceManager.NoteAgentError { throw MCPToolError(e.message) }
        for m in r.moves { ReaderWindowController.noteMoved(from: m.from, to: m.to, in: ws) }
        let old = String(prefix.dropLast())
        let o: MCPObject = ["source": src.name, "old_folder": old, "folder": r.folder, "changed": old != r.folder,
                            "notes_moved": r.moves.count,
                            "notes": r.moves.prefix(200).map { ["old_ref": $0.from.key, "ref": $0.to.key, "title": $0.to.title] as MCPObject }]
        guard !r.moves.isEmpty else { return (o, nil) }
        var moved: [NoteRef: NoteRef?] = [:]
        for m in r.moves { moved[m.from] = m.to }
        return (o, NoteScanInput(before: before, after: ws.wiki.snapshot(), moved: moved, files: allNoteFiles(ws), workspace: ws))
    }

    // MARK: - delete_markdown

    /// `delete_markdown`：把一篇移到系统废纸篓（`§16`，同界面上的「移到废纸篓…」）。先存盘，废纸篓里那份是最新的。
    func deleteMarkdown(noteRef: String?, windowId: String?, workspacePath: String?) throws -> (json: MCPObject, scan: NoteScanInput) {
        let (ws, ref) = try markdownTarget(noteRef: noteRef, windowId: windowId, workspacePath: workspacePath)
        try flushBeforeMoving(ws, [ref], verb: "deleting")
        let before = ws.wiki.snapshot()
        let source = ws.noteSource(id: ref.sourceID)
        let trashed: URL?
        do { trashed = try ws.trashNoteForAgent(ref) }
        catch let e as WorkspaceManager.NoteAgentError { throw MCPToolError(e.message) }
        // 开着它的标签 / 小窗下一拍自己关（`closeMarkdownIfGone` / `noteTreeChanged`），与界面删除一样
        let o: MCPObject = ["ref": ref.key, "title": ref.title, "source": source?.name ?? ref.sourceID,
                            "source_kind": source?.kind.rawValue ?? "unknown",
                            "relative_path": ref.relPath, "trash_path": trashed?.path ?? NSNull()]
        return (o, NoteScanInput(before: before, after: ws.wiki.snapshot(), moved: [ref: nil], files: allNoteFiles(ws), workspace: ws))
    }

    // MARK: - open_markdown

    func openMarkdown(noteRef: String, workspacePath: String?, activate: Bool) throws -> MCPObject {
        let (ws, ref) = try markdownTarget(noteRef: noteRef, windowId: nil, workspacePath: workspacePath)
        guard let delegate = AppDelegate.shared else { throw MCPToolError("app is not ready") }
        let (c, tab) = try delegate.show(.markdown(ref), in: ws, activate: activate)
        return ["ref": ref.key, "title": ref.title, "session_id": tab.id.uuidString,
                "window_id": c.windowId.uuidString, "link": link(ws, markdown: ref.key)]
    }

    // MARK: - add_markdown_image

    /// `add_markdown_image` 第一步（`MARKDOWN-NOTES-PLAN.md §16`）：认笔记、看它所在的源写得进去（不是服务器镜像、在这台电脑上）。
    /// 图片放在**笔记所在源根下的 `attachments/`**（一处，不在每个目录里各冒一个），正文写 `![[文件名]]`——
    /// 按文件名全库找（`NoteIndex.file(for:)` 的第二步，同 Obsidian「尽量短的路径」），所以文件名带内容哈希、不会重名。
    func markdownImageTarget(noteRef: String?, windowId: String?, workspacePath: String?) throws -> (WorkspaceManager, NoteRef, URL) {
        let (ws, ref) = try markdownTarget(noteRef: noteRef, windowId: windowId, workspacePath: workspacePath)
        let root: URL
        do { root = try ws.agentWritableRoot(ref.sourceID, verb: "changed").1 }
        catch let e as WorkspaceManager.NoteAgentError { throw MCPToolError(e.message) }
        return (ws, ref, root.appendingPathComponent("attachments", isDirectory: true))
    }

    /// 第二步：图写进 `attachments/`（同名同内容就复用）、重扫让 `![[…]]` 认得它，再在正文里插一行（同 `edit_markdown` 的插入，
    /// 推回开着的编辑器）。`afterLine` nil = 末尾。
    func insertMarkdownImage(_ ws: WorkspaceManager, _ ref: NoteRef, dir: URL, fileName: String, data: Data,
                             afterLine: Int?, caption: String?, displayWidth: Int?) throws -> MCPObject {
        let (current, editors) = try markdownForWrite(ws, ref, expectedRevision: nil)
        let url = dir.appendingPathComponent(fileName)
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
            } catch { throw MCPToolError("could not save the image: \(error.localizedDescription)") }
            ws.refreshNotes()   // 附件进 `[[…]]` 索引（`addFile`），编辑器里的 `![[…]]` 才找得到它
        }
        var lines = ["![[\(fileName)\(displayWidth.map { "|\($0)" } ?? "")]]"]
        if let caption, !caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { lines.append(caption) }
        let total = MCPMarkdownText.lineCount(current)
        let at = min(max(afterLine ?? total, 0), total)
        let result: MCPMarkdownText.EditResult
        do { result = try MCPMarkdownText.apply([.insert(afterLine: at, text: lines.joined(separator: "\n"))], to: current) }
        catch let e as MCPMarkdownText.EditError { throw MCPToolError("\(e.message). The image was saved but not inserted.") }
        try commitMarkdown(ws, ref, old: current, new: result.text, editors: editors)
        var o = markdownWriteResult(ws, ref, result.text)
        o["image_file"] = url.path
        o["embed"] = lines[0]
        o["inserted_after_line"] = at
        o["changed_lines"] = result.changedLines.map { [$0.lowerBound, $0.upperBound] }
        return o
    }

    // MARK: - markdown_links

    /// `markdown_links` 要的东西：给了笔记 → 它此刻的正文（含没存的输入）；全部笔记文件与当前索引。
    struct LinkScanInput {
        let target: NoteRef?
        let targetText: String?
        let index: NoteIndex
        let files: [(ref: NoteRef, url: URL)]
        let sourceNames: [String: String]
    }

    func markdownLinksInput(noteRef: String?, windowId: String?, workspacePath: String?, wholeWorkspace: Bool) throws -> LinkScanInput {
        if wholeWorkspace {
            let ws = try manager(workspacePath: workspacePath)
            return LinkScanInput(target: nil, targetText: nil, index: ws.wiki.snapshot(), files: allNoteFiles(ws),
                                 sourceNames: Dictionary(ws.noteSources.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }))
        }
        let (ws, ref) = try markdownTarget(noteRef: noteRef, windowId: windowId, workspacePath: workspacePath)
        guard let text = liveMarkdown(ws, ref).text else {
            throw MCPToolError("the Markdown file for “\(ref.title)” cannot be read; it may have been moved or deleted")
        }
        return LinkScanInput(target: ref, targetText: text, index: ws.wiki.snapshot(), files: allNoteFiles(ws),
                             sourceNames: Dictionary(ws.noteSources.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }))
    }
}

/// 读全部笔记正文认链接（主线程外跑；只用值类型与纯函数）。
enum MCPNoteScan {
    /// 断掉的 `[[…]]`：哪篇、哪几个写法（按笔记顺序）。
    static func brokenLinks(_ s: MCPFacade.NoteScanInput) async -> [(ref: NoteRef, names: [String])] {
        await Task.detached(priority: .userInitiated) {
            s.files.compactMap { f in
                guard let text = MarkdownImport.readText(f.url) else { return nil }
                let names = NoteIndex.linksBroken(in: text, before: s.before, after: s.after, moved: s.moved)
                return names.isEmpty ? nil : (f.ref, names)
            }
        }.value
    }

    struct Occurrence {
        let note: NoteRef
        let line: Int
        let raw: String
        let target: String
        /// 指到的笔记（书 / 书页时为 nil，看 `pointsTo`）。
        let resolved: NoteRef?
        /// 指到哪（笔记、书或书页，`KNOWLEDGE-LINKS-PLAN.md`）；nil = 断了。
        let pointsTo: LinkTarget?
    }

    /// 某篇链出去的（每一处）、链到它的（每一处，含自己链自己）；不给笔记 = 全库解析不到的那些。
    static func links(_ s: MCPFacade.LinkScanInput) async -> (outgoing: [Occurrence], incoming: [Occurrence], broken: [Occurrence]) {
        await Task.detached(priority: .userInitiated) {
            func occ(_ ref: NoteRef, _ text: String) -> [Occurrence] {
                MarkdownLink.wikiOccurrences(text).map {
                    // 括号里的整串（含 `#page=`）交给 `target(for:)`：`[[书名#page=12]]` 指到书页，不算断
                    var inner = $0.raw
                    if inner.hasPrefix("!") { inner.removeFirst() }
                    inner = String(inner.dropFirst(2).dropLast(2))
                    let t = s.index.target(for: inner)
                    var note: NoteRef? = nil
                    if case .note(let r)? = t { note = r }
                    return Occurrence(note: ref, line: $0.line, raw: $0.raw, target: $0.target, resolved: note, pointsTo: t)
                }
            }
            var outgoing: [Occurrence] = [], incoming: [Occurrence] = [], broken: [Occurrence] = []
            if let t = s.target, let text = s.targetText { outgoing = occ(t, text) }
            for f in s.files {
                let text: String?
                if f.ref == s.target { text = s.targetText } else { text = MarkdownImport.readText(f.url) }
                guard let text else { continue }
                for o in occ(f.ref, text) {
                    if let t = s.target { if o.resolved == t { incoming.append(o) } }
                    else if o.pointsTo == nil { broken.append(o) }
                }
            }
            return (outgoing, incoming, broken)
        }.value
    }
}

extension MCPFacade {
    // MARK: - Markdown 笔记（read_markdown / edit_markdown / update_markdown）

    /// 一个工作区里按 `note_ref` 认笔记：清单里有的；刚建、还没扫进清单的文件按 key 直接认，前提是文件确实在。
    private static func note(_ key: String, in ws: WorkspaceManager) -> NoteRef? {
        if let hit = ws.note(key: key) { return hit.ref }
        if let r = NoteRef(key: key), let url = ws.noteURL(r), FileManager.default.fileExists(atPath: url.path) { return r }
        return nil
    }

    /// 要读写哪一篇：
    /// - 给了 `note_ref`（`NoteRef.key` / 库行 UUID / 笔记名字，同 `unireader://…&md=`）→ 就是它，**不必开着**；
    ///   工作区 = `workspace`（路径或名字）> `window_id` 那扇 > key 编辑区所在 > key 阅读窗 > 别的开着的工作区里唯一有它的那个；
    /// - 没给 → `window_id` 那扇的活动标签；再没给 → key 窗口里的编辑区（含笔记小窗）；再不行 → key 阅读窗的活动标签。
    func markdownTarget(noteRef: String?, windowId: String?, workspacePath: String?) throws -> (WorkspaceManager, NoteRef) {
        if let key = noteRef, !key.isEmpty {
            // 指定了工作区 / 窗口：只在那里找
            if (workspacePath?.isEmpty == false) || windowId != nil {
                let ws = try workspacePath.flatMap { $0.isEmpty ? nil : $0 }.map { try manager(workspacePath: $0) }
                    ?? controller(windowId: windowId ?? "").workspace
                guard let r = Self.note(key, in: ws) else {
                    throw MCPToolError("Markdown note '\(key)' not found in workspace “\(ws.name)”; call list_markdown_notes for valid note_ref values")
                }
                return (ws, r)
            }
            // 没指定：key 编辑区 / key 阅读窗的工作区先找；没有再看别的开着的工作区——用户中途切到别的工作区窗口，
            // 按 note_ref 读原来那边的笔记也得找得到（2026-12-12 Agent 反映）。别处只有一处有 → 就是它；好几处 → 报错列出来
            let first = MarkdownDocView.keyEditor?.workspace ?? (try? manager(workspacePath: nil))
            if let first, let r = Self.note(key, in: first) { return (first, r) }
            let others = WorkspaceRegistry.shared.openManagers.filter { $0 !== first }
            let hits = others.compactMap { m in Self.note(key, in: m).map { (m, $0) } }
            if hits.count == 1 { return hits[0] }
            let here = first.map { "is not in “\($0.name)” and " } ?? ""
            if hits.count > 1 {
                throw MCPToolError("Markdown note '\(key)' \(here)is in several open workspaces (\(hits.map { "“\($0.0.name)”" }.joined(separator: ", "))); pass workspace (its name or .unrd path)")
            }
            let searched = ([first].compactMap { $0 } + others).map { "“\($0.name)”" }.joined(separator: ", ")
            throw MCPToolError("Markdown note '\(key)' not found in any open workspace (\(searched.isEmpty ? "none is open" : searched)); call list_markdown_notes for valid note_ref values")
        }
        if let windowId {
            let c = try controller(windowId: windowId)
            guard let ref = c.tabs.tab.noteRef else {
                throw MCPToolError("the active tab of window \(windowId) is not a Markdown note; pass note_ref (see list_markdown_notes)")
            }
            return (c.workspace, ref)
        }
        if let e = MarkdownDocView.keyEditor { return (e.workspace, e.ref) }
        guard let c = keyController else { throw MCPToolError("no reader window is open") }
        guard let ref = c.tabs.tab.noteRef else {
            throw MCPToolError("no Markdown note is active; pass note_ref (see list_markdown_notes / get_state)")
        }
        return (c.workspace, ref)
    }

    /// 这篇此刻的正文：开在编辑器里就取编辑器里的（含还没走完 0.8 秒自动保存的输入），否则读文件。
    /// `conflict` = 同一篇开在好几个编辑器里、各自的未保存正文不一样（此时不许写）。
    func liveMarkdown(_ ws: WorkspaceManager, _ ref: NoteRef) -> (text: String?, editors: [MarkdownDocView], conflict: Bool) {
        let editors = MarkdownDocView.editors(showing: ref, in: ws)
        let texts = editors.map(\.currentText)
        if let first = texts.first {
            // key 窗口里那份优先（用户正在打字的就是它）
            let key = editors.first { $0.window?.isKeyWindow == true }?.currentText ?? first
            return (key, editors, Set(texts).count > 1)
        }
        return (ws.noteBody(ref), [], false)
    }

    /// 写入前的共同检查：读得到、没有多份不一致的未保存正文、revision 对得上（给了的话）。
    func markdownForWrite(_ ws: WorkspaceManager, _ ref: NoteRef, expectedRevision: String?) throws -> (String, [MarkdownDocView]) {
        let live = liveMarkdown(ws, ref)
        guard let current = live.text else {
            throw MCPToolError("the Markdown file cannot be read; it may have been moved or deleted")
        }
        guard !live.conflict else {
            throw MCPToolError("this note is open in several editors with different unsaved edits; ask the user to resolve them before writing")
        }
        if let expectedRevision, !expectedRevision.isEmpty, expectedRevision != Self.markdownRevision(current) {
            throw MCPToolError("the Markdown note changed after it was read; call read_markdown again, merge the user's latest text, and retry")
        }
        return (current, live.editors)
    }

    /// 原子写文件 + 推回所有正显示这篇的编辑器（防它们稍后的自动保存把 Agent 的改动盖回去）。
    func commitMarkdown(_ ws: WorkspaceManager, _ ref: NoteRef, old: String, new: String,
                                editors: [MarkdownDocView]) throws {
        if old != new {
            do { try ws.saveNoteBody(ref, text: new) } catch {
                throw MCPToolError("failed to save the Markdown note: \(error.localizedDescription)")
            }
        }
        for e in editors { e.applySavedText(new) }
    }

    func markdownWriteResult(_ ws: WorkspaceManager, _ ref: NoteRef, _ text: String) -> MCPObject {
        ["ref": ref.key,
         "title": ref.title,
         "link": link(ws, markdown: ref.key),
         "revision": Self.markdownRevision(text),
         "characters": text.count,
         "line_count": MCPMarkdownText.lineCount(text)]
    }

    /// 笔记清单（给 `note_ref` 用）。`folder` 按源内相对路径前缀筛，`query` 按标题 / 路径子串筛。
    func markdownNotes(workspacePath: String?, source: String?, folder: String?, query: String?, limit: Int) throws -> MCPObject {
        let ws = try manager(workspacePath: workspacePath)
        let open = Set(controllers(for: ws).compactMap { $0.tabs.tab.noteRef })
        var notes = ws.allNotes
        if let source, !source.isEmpty {
            notes = notes.filter { n in n.ref.sourceID == source || ws.noteSource(id: n.ref.sourceID)?.name == source }
        }
        if let folder, !folder.isEmpty {
            let f = folder.hasSuffix("/") ? folder : folder + "/"
            notes = notes.filter { $0.ref.relPath.hasPrefix(f) }
        }
        if let query, !query.isEmpty {
            notes = notes.filter {
                $0.title.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                    || $0.ref.relPath.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
        let total = notes.count
        let rows: [MCPObject] = notes.prefix(limit).map { n in
            let src = ws.noteSource(id: n.ref.sourceID)
            return ["ref": n.ref.key, "title": n.title,
                    "source": src?.name ?? n.ref.sourceID,
                    "source_kind": src?.kind.rawValue ?? "unknown",
                    "relative_path": n.ref.relPath,
                    "link": link(ws, markdown: n.ref.key),
                    "is_active_tab": open.contains(n.ref)]
        }
        return ["workspace": workspaceDTO(ws),
                "sources": ws.noteSources.map { ["id": $0.id, "name": $0.name, "kind": $0.kind.rawValue] as MCPObject },
                "notes": rows, "total": total, "truncated": total > rows.count]
    }

    enum MarkdownReadMode {
        case lines(offset: Int, limit: Int)
        case search(query: String, caseSensitive: Bool)
        case outline
    }

    static let markdownReadMaxChars = 60_000
    static let markdownSearchMaxHits = 200

    /// `read_markdown`：按行分页（带行号）/ 行内搜索 / 标题大纲。
    func readMarkdown(noteRef: String?, windowId: String?, workspacePath: String?,
                      mode: MarkdownReadMode) throws -> (json: MCPObject, text: String) {
        let (ws, ref) = try markdownTarget(noteRef: noteRef, windowId: windowId, workspacePath: workspacePath)
        let live = liveMarkdown(ws, ref)
        guard let text = live.text else {
            throw MCPToolError("the Markdown file for “\(ref.title)” cannot be read; it may have been moved or deleted")
        }
        let total = MCPMarkdownText.lineCount(text)
        let unsaved = !live.editors.isEmpty && ws.noteBody(ref) != text
        var o = markdownDTO(ws, ref, includeText: false)
        o["revision"] = Self.markdownRevision(text)
        o["line_count"] = total
        o["characters"] = text.count
        o["open_in_editor"] = !live.editors.isEmpty
        o["unsaved_edits"] = unsaved
        var head = "“\(ref.title)” · note_ref \(ref.key) · \(total) lines · revision \(o["revision"] ?? "")"
        if unsaved { head += " · includes edits not autosaved yet" }
        var body: String
        switch mode {
        case let .lines(offset, limit):
            let p = MCPMarkdownText.page(text, offset: offset, limit: limit, maxChars: Self.markdownReadMaxChars)
            o["mode"] = "lines"
            o["start_line"] = p.startLine
            o["end_line"] = p.endLine
            o["truncated"] = p.truncated
            o["next_offset"] = p.truncated ? p.endLine + 1 : NSNull()
            o["text"] = p.text
            if total == 0 { body = "(the note is empty)" }
            else if p.startLine == 0 { body = "(offset \(offset) is past the end; the note has \(total) lines)" }
            else {
                body = "Lines \(p.startLine)-\(p.endLine) of \(total):\n\(p.numbered)"
                if p.truncated { body += "\n… more lines follow; call read_markdown with offset \(p.endLine + 1)" }
            }
        case let .search(query, caseSensitive):
            let r = MCPMarkdownText.search(text, query: query, caseSensitive: caseSensitive, limit: Self.markdownSearchMaxHits)
            o["mode"] = "search"
            o["match_count"] = r.total
            o["matches"] = r.hits.map { ["line": $0.line, "text": $0.text] as MCPObject }
            if r.hits.isEmpty { body = "No line contains “\(query)”." }
            else {
                body = "\(r.total) matching line(s) for “\(query)”:\n"
                    + r.hits.map { MCPMarkdownText.numbered([Substring($0.text)], firstLine: $0.line) }.joined(separator: "\n")
                if r.total > r.hits.count { body += "\n… \(r.total - r.hits.count) more; narrow the query" }
                body += "\nUse offset/limit around these line numbers to read context."
            }
        case .outline:
            let hs = MCPMarkdownText.outline(text)
            o["mode"] = "outline"
            o["headings"] = hs.map { ["line": $0.line, "level": $0.level, "title": $0.title] as MCPObject }
            body = hs.isEmpty ? "No headings."
                : "Headings (line: title):\n" + hs.map {
                    "\($0.line): \(String(repeating: "  ", count: $0.level - 1))\(String(repeating: "#", count: $0.level)) \($0.title)"
                }.joined(separator: "\n")
        }
        return (o, head + "\n\n" + body)
    }

    /// `edit_markdown`：按原文精确匹配替换 / 按行号插入，整批原子生效。
    func editMarkdown(noteRef: String?, windowId: String?, workspacePath: String?, expectedRevision: String?,
                      edits: [MCPMarkdownText.Edit]) throws -> (json: MCPObject, text: String) {
        let (ws, ref) = try markdownTarget(noteRef: noteRef, windowId: windowId, workspacePath: workspacePath)
        let (current, editors) = try markdownForWrite(ws, ref, expectedRevision: expectedRevision)
        let result: MCPMarkdownText.EditResult
        do { result = try MCPMarkdownText.apply(edits, to: current) }
        catch let e as MCPMarkdownText.EditError {
            let which = e.index > 0 && edits.count > 1 ? "edit #\(e.index): " : ""
            throw MCPToolError("\(which)\(e.message). No change was made.")
        }
        try commitMarkdown(ws, ref, old: current, new: result.text, editors: editors)
        var o = markdownWriteResult(ws, ref, result.text)
        o["replacements"] = result.counts
        o["changed_lines"] = result.changedLines.map { [$0.lowerBound, $0.upperBound] }
        let ranges = result.changedLines.map { $0.count == 1 ? "\($0.lowerBound)" : "\($0.lowerBound)-\($0.upperBound)" }
        let snippet = MCPMarkdownText.snippet(result.text, around: result.changedLines, context: 3, maxLines: 120)
        let text = "Edited “\(ref.title)” · \(edits.count) edit(s) · changed line(s) \(ranges.joined(separator: ", ")) · revision \(o["revision"] ?? "")\n\n\(snippet)"
        return (o, text)
    }

    /// `update_markdown`：整篇替换。revision 是乐观锁：用户在 Agent 读完后又敲了字，就拒绝覆盖。
    func updateMarkdown(noteRef: String?, windowId: String?, workspacePath: String?,
                        expectedRevision: String, text: String) throws -> MCPObject {
        let (ws, ref) = try markdownTarget(noteRef: noteRef, windowId: windowId, workspacePath: workspacePath)
        let (current, editors) = try markdownForWrite(ws, ref, expectedRevision: expectedRevision)
        try commitMarkdown(ws, ref, old: current, new: text, editors: editors)
        return markdownWriteResult(ws, ref, text)
    }

    /// `create_markdown`：新建一篇笔记（`MARKDOWN-NOTES-PLAN.md §14`）。`source` = 源的 id 或名字（默认内建 `Notes/`），
    /// `folder` 相对源根（不在就建）；同名已有 → 报错不改名，除非 `overwrite`（2026-12-21，`MCP-PLAN.md §41`）：
    /// 那就整篇换掉、旧文件先进废纸篓（内容一样不动）。`open` = 建完在这个工作区的窗口里打开（「跟随 Agent」由调用方先查）。
    func createMarkdown(title: String, text: String, source: String?, folder: String, workspacePath: String?,
                        open: Bool, overwrite: Bool = false) throws -> MCPObject {
        let ws = try manager(workspacePath: workspacePath)
        let src = try noteSourceOrDefault(ws, source)
        let ref: NoteRef
        var status = "created"
        if overwrite, let old = ws.existingNote(named: title, in: src.id, folder: folder) {
            status = try overwriteMarkdown(ws, old, text: text)
            ref = old
        } else {
            do { ref = try ws.createNote(named: title, text: text, in: src.id, folder: folder) }
            catch let e as WorkspaceManager.NoteAgentError { throw MCPToolError(e.message) }
        }
        var o = markdownWriteResult(ws, ref, text)
        o["status"] = status
        o["source"] = src.name
        o["relative_path"] = ref.relPath
        var opened = false
        if open, (try? AppDelegate.shared?.show(.markdown(ref), in: ws, activate: true)) != nil {
            opened = true
        }
        o["opened"] = opened
        return o
    }

    /// `get_state` 里的一个标签。按 `DocTabModel.content` 分支，键与 `MCPTools.getState` 的 schema 一一对应（自测 `mcpSchemas` 逐键校验）。
    private func tabDTO(_ c: ReaderWindowController, _ tab: DocTabModel) -> MCPObject {
        let s = tab.session
        let content = tab.content
        var o: MCPObject = ["session_id": tab.id.uuidString, "is_active": tab.isActive,
                            "content_type": TabContent.kind(of: content).rawValue, "document_id": NSNull()]
        switch content {
        case .pdf(let d)?:
            o["document_id"] = d
            o["title"] = tab.tabTitle
            o["page"] = PageNo.external(s.currentPageIndex)
            o["page_count"] = s.pdf?.pageCount ?? 0
            o["zoom"] = Double(s.readZoom)
            o["canvas_mode"] = s.canvasMode
            o["file_missing"] = tab.missingDoc != nil
        case .markdown(let ref)?:
            o["title"] = ref.title
            o["markdown"] = markdownDTO(c.workspace, ref, includeText: false)
        case .board(let bid)?:
            o["title"] = tab.tabTitle
            o["board_id"] = bid.uuidString
        case .exercises(let scope)?:
            o["title"] = tab.tabTitle
            o["exercises"] = Self.scopeDTO(scope)
        case .schedule?:
            o["title"] = tab.tabTitle
        case .web(let wid)?:
            o["title"] = tab.tabTitle
            o["web_id"] = wid
        case .image(let ref)?:
            o["title"] = tab.tabTitle
            o["note_ref"] = ref.key
        case nil:
            break
        }
        return o
    }

    func windowDTO(_ c: ReaderWindowController, isKey: Bool) -> MCPObject {
        ["window_id": c.windowId.uuidString,
         "is_key": isKey,
         "workspace": workspaceDTO(c.workspace),
         "tabs": [tabDTO(c, c.tabs.tab)]]
    }

    /// 哪些标签正显示这篇（跨所有窗口）。
    func sessionsShowing(_ documentId: String) -> [DocTabModel] {
        controllers.map(\.tabs.tab).filter { $0.docID == documentId }
    }

    /// 回到 App 里这个位置的 `unireader://` 链接（`DeepLink`）：Agent 写进 Obsidian / 清单里，点了就回来。
    /// 带 `ws` 路径 + `wsid`（有才带，盘换了挂载点靠它找回）；`page` 对外 1 起。
    /// 各 DTO 的 `link` 字段：`WorkspaceManager.deepLink` 的字符串形态。
    func link(_ ws: WorkspaceManager, doc: String? = nil, page: Int? = nil, frac: Double? = nil,
              note: UUID? = nil, markdown: String? = nil, exercise: String? = nil) -> String {
        ws.deepLink(doc: doc, page: page, frac: frac, note: note, markdown: markdown, exercise: exercise).absoluteString
    }

    func documentDTO(_ ws: WorkspaceManager, _ d: LibDocument) -> MCPObject {
        let f = ws.fileInfo(documentId: d.id)
        return ["id": d.id,
                "link": link(ws, doc: d.id),
                "title": d.title,
                "page_count": d.pageCount,
                "group": d.group,
                "read_page": PageNo.external(d.readPage),
                "read_frac": d.readFrac,
                "last_opened_at": MCPJSON.iso(d.lastOpenedAt),
                "added_at": MCPJSON.iso(d.addedAt),
                "file": ["path": f.path ?? NSNull(), "exists": f.exists, "in_workspace": f.inWorkspace] as MCPObject,
                "content_hash": f.hash,
                "open_in": sessionsShowing(d.id).map { $0.id.uuidString }]
    }
}
