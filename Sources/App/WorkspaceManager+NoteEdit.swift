import Foundation
import CryptoKit
import UniCore
import UniStore

/// Markdown 笔记的增删改：新建、改名、挪目录（联动改链接）、删除（`MARKDOWN-NOTES-PLAN.md`；清理方案 T18 从 WorkspaceManager+Markdown 拆出）。
extension WorkspaceManager {
    // MARK: - 增删改

    /// 新建一篇空笔记（默认落在内建源根目录；`subdir` 给相对源根的子目录）。
    func createNote(title: String, in sourceID: String = NoteRoot.workspaceID, folder subdir: String = "") throws -> NoteRef {
        try requireWritable(sourceID)
        let root = try noteRoot(sourceID)
        let clean = title.trimmed.nonEmpty ?? L("Untitled Note")
        var used = Set(allNotes.filter { $0.ref.sourceID == sourceID }.map { $0.ref.relPath.lowercased() })
        let rel = MarkdownImport.availablePath(
            [subdir.trimmed.nonEmpty, MarkdownImport.safeFileName(clean) + ".md"]
                .compactMap { $0 }.joined(separator: "/"), used: &used)
        let url = root.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try MarkdownImport.writeAtomically("", to: url)
        refreshNotes()
        return NoteRef(sourceID: sourceID, relPath: rel)
    }

    /// Agent 建 / 改名笔记时的错误（MCP `create_markdown` / `rename_markdown` 把 `message` 原样回给 Agent，所以是英文）。
    struct NoteAgentError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// 新建一篇带正文的笔记（MCP `create_markdown`，`MARKDOWN-NOTES-PLAN.md §14`，用户 2026-11-12：Agent 只能绕过 App 直接写文件）。
    /// 与上面那个（界面上的「新建笔记」）不同：**名字撞了不改名、直接报错**——Agent 往往要的就是这个名字，`[[…]]` 也按名字认；
    /// 目录不在就建（`folder` 相对源根，多级可以）；引用目录的根必须在这台电脑上（不在时 `noteRootURL` 给的是别台电脑的路径，
    /// 别在本机凭空建出一串目录）。只写这一个新文件，别的一概不碰（红线 9）。
    func createNote(named title: String, text: String, in sourceID: String, folder: String) throws -> NoteRef {
        guard let src = noteSource(id: sourceID), let root = noteRootURL(src) else {
            throw NoteAgentError(message: "note source '\(sourceID)' not found; see sources in list_markdown_notes")
        }
        guard !isMirrorSource(sourceID) else {
            throw NoteAgentError(message: "\(src.name) is a read-only copy from the server here; the note can only be created on a Mac that has this folder")
        }
        // 文件名与目录的规则（纯函数，`Packages/UniReaderKit/Tests/UniCoreTests/MarkdownLinkTests.swift` 测它）
        let rel: String
        switch MarkdownImport.newNotePath(title: title, folder: folder) {
        case .failure(let why): throw NoteAgentError(message: why.reason)
        case .success(let r): rel = r
        }
        let fm = FileManager.default
        guard src.kind == .workspace || NoteRoot.directoryExists(root.path) else {
            throw NoteAgentError(message: "the folder of note source \(src.name) is not on this Mac")
        }
        let url = root.appendingPathComponent(rel)
        // 已有同名（清单里的，或刚写进磁盘还没扫到的；APFS 默认不分大小写）→ 报错，告诉它用哪个工具改
        if let hit = allNotes.first(where: { $0.ref.sourceID == sourceID && $0.ref.relPath.lowercased() == rel.lowercased() }) {
            throw NoteAgentError(message: "a note already exists at \(src.name)/\(hit.ref.relPath) (note_ref \(hit.ref.key)); change it with edit_markdown or update_markdown, or pick another title")
        }
        guard !fm.fileExists(atPath: url.path) else {
            throw NoteAgentError(message: "a file already exists at \(src.name)/\(rel); pick another title")
        }
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try MarkdownImport.writeAtomically(text, to: url)
        } catch {
            throw NoteAgentError(message: "could not write the note: \(error.localizedDescription)")
        }
        refreshNotes()
        return NoteRef(sourceID: sourceID, relPath: rel)
    }

    /// MCP `create_markdown` 带 `overwrite`（2026-12-21，`MCP-PLAN.md §41`）：这个名字在这个位置上已有的那篇
    /// （清单里的，或刚写进磁盘还没扫到的；不分大小写，同 `createNote(named:)` 的查法）。没有 / 名字不合法 → nil。
    func existingNote(named title: String, in sourceID: String, folder: String) -> NoteRef? {
        guard case .success(let rel) = MarkdownImport.newNotePath(title: title, folder: folder),
              let root = noteSource(id: sourceID).flatMap({ noteRootURL($0) }) else { return nil }
        if let hit = allNotes.first(where: { $0.ref.sourceID == sourceID && $0.ref.relPath.lowercased() == rel.lowercased() }) {
            return hit.ref
        }
        return FileManager.default.fileExists(atPath: root.appendingPathComponent(rel).path) ? NoteRef(sourceID: sourceID, relPath: rel) : nil
    }

    /// 整篇换掉一篇已有笔记：**旧文件先进系统废纸篓、再写新的**（红线 11；同导入目录时覆盖同名文件的规矩）。
    /// 调用方先让开着它的编辑器存盘（废纸篓里那份才含用户最后打的字），写完再把新正文推给它们。
    func replaceNoteBody(_ ref: NoteRef, text: String) throws {
        try requireWritable(ref.sourceID)
        guard let url = noteURL(ref) else { throw WorkspaceError.invalid(L("That folder is not on this Mac.")) }
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
        try saveNoteBody(ref, text: text)
    }

    /// 新建一个空文件夹（`parent` 给相对源根的上级目录，空 = 源根）。撞名加 ` 2`、` 3`（同 Finder「新建文件夹」）。
    /// 返回新目录相对源根的路径。
    ///
    /// 空目录本来就会进侧栏的树（`refreshNotes` 把子目录清单一起交给 `NoteFolder.build`），所以建完重扫一遍就出来了。
    /// ⚠️ 同步（离线镜像 / 服务器）只认文件：空文件夹不会出现在别的设备上，放进第一篇笔记之后才跟过去。
    @discardableResult
    func createNoteFolder(named name: String, in sourceID: String = NoteRoot.workspaceID, parent: String = "") throws -> String {
        try requireWritable(sourceID)
        let root = try noteRoot(sourceID)
        guard let src = noteSource(id: sourceID) else { throw WorkspaceError.invalid(L("That folder is not on this Mac.")) }
        let base = MarkdownImport.safeFileName(name.trimmed.nonEmpty ?? L("Untitled Folder"))
        // 点开头的目录扫描时一律跳过（`walkDirs`），`trash` 也是——建了也看不见，直接拒绝
        guard !base.hasPrefix("."), base.lowercased() != "trash" else {
            throw WorkspaceError.invalid(L("Folder names can’t start with a dot or be “trash”."))
        }
        let dirRel = parent.trimmed
        let dir = dirRel.isEmpty ? root : root.appendingPathComponent(dirRel, isDirectory: true)
        let fm = FileManager.default
        // 上级得在：引用目录在这台电脑上不在时 `noteRootURL` 给的是别台电脑的路径，别顺手在本机建出一串目录来。
        // 内建 `Notes/` 一篇笔记都没有时可能还没建出来，那个例外
        guard NoteRoot.directoryExists(dir.path) || (src.kind == .workspace && dirRel.isEmpty) else {
            throw WorkspaceError.invalid(L("That folder is not on this Mac."))
        }
        // 同级里已有的名字（文件和目录都算，不分大小写——APFS 默认不分）
        let used = Set(((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).map { $0.lowercased() })
        var pick = base
        var n = 2
        while used.contains(pick.lowercased()) { pick = "\(base) \(n)"; n += 1 }
        let rel = dirRel.isEmpty ? pick : dirRel + "/" + pick
        try fm.createDirectory(at: root.appendingPathComponent(rel, isDirectory: true), withIntermediateDirectories: true)
        refreshNotes()
        return rel
    }

    /// 改名 = **改文件名**（标题就是文件名，Obsidian 的惯例）。
    ///
    /// 指向它的 `[[旧名字]]` 由调用方改完之后联动改成新名字（`NoteRelink`，用户 2026-11-17 定；此前是断链不修）。
    /// 调用方：改之前 `MarkdownDocView.flushEditors`、改完 `ReaderWindowController.noteMoved`（见 `moveNote` 的注释）。
    func renameNote(_ ref: NoteRef, to title: String) throws -> NoteRef {
        try requireWritable(ref.sourceID)
        let root = try noteRoot(ref.sourceID)
        guard let clean = title.trimmed.nonEmpty else { return ref }   // 名字清空 = 不改
        let url = root.appendingPathComponent(ref.relPath)
        let ext = url.pathExtension.nonEmpty ?? "md"
        let newRel = [ref.folder.nonEmpty, MarkdownImport.safeFileName(clean) + "." + ext]
            .compactMap { $0 }.joined(separator: "/")
        guard newRel != ref.relPath else { return ref }
        let dst = root.appendingPathComponent(newRel)
        // 只改大小写（`abc` → `ABC`）：APFS 默认不分大小写，`fileExists` 认的是它自己，不算撞名（`moveItem` 改得了）
        guard newRel.lowercased() == ref.relPath.lowercased() || !FileManager.default.fileExists(atPath: dst.path) else {
            throw WorkspaceError.invalid(L("A note with that name already exists in this folder."))
        }
        try FileManager.default.moveItem(at: url, to: dst)
        remapNoteOrder(source: ref.sourceID) { $0 == ref.relPath ? newRel : nil }   // 侧栏里还在原来的位置
        refreshNotes()
        return NoteRef(sourceID: ref.sourceID, relPath: newRel)
    }

    /// 编辑区里粘贴 / 拖进来的图片（引擎 v0.8.0 的粘贴图片回调；用户 2026-12-02 定）存到哪：
    /// **笔记所在源根下的 `attachments/`**——和 Agent 往笔记里插图（MCP `add_markdown_image`）同一处，正文写 `![[文件名]]`、按文件名全库找。
    /// 文件名 = 名字前 40 字 + 内容哈希前 8 位（不会重名，同一张图粘两次复用同一个文件）；写进新文件后重扫，让 `![[…]]` 当场认得它。
    /// 服务器镜像、引用目录不在这台电脑上 = nil（不插入）。返回文件名。
    func saveNoteAttachment(_ data: Data, baseName: String, ext: String, for ref: NoteRef) -> String? {
        guard !data.isEmpty, let root = try? agentWritableRoot(ref.sourceID, verb: "changed").1 else { return nil }
        let dir = root.appendingPathComponent("attachments", isDirectory: true)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined().prefix(8)
        let base = MarkdownImport.safeFileName(String(baseName.trimmingCharacters(in: .whitespaces).prefix(40)))
        let e = ext.isEmpty ? "png" : ext.lowercased()
        let name = "\(base.isEmpty ? "image" : base)-\(hash).\(e)"
        let url = dir.appendingPathComponent(name)
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
            } catch {
                DiagLog.ws("[MD] 粘贴的图片存不进 \(dir.path)：\(error.localizedDescription)")
                return nil
            }
            refreshNotes()   // 附件进 `[[…]]` 索引（`addFile`），编辑器里的 `![[…]]` 才找得到它（同步，返回时已经认得）
        }
        return name
    }

    /// Agent 要写某个源之前的共同检查：源在、不是服务器镜像、引用目录在这台电脑上。返回源与它的根目录。
    func agentWritableRoot(_ sourceID: String, verb: String) throws -> (NoteRoot, URL) {
        guard let src = noteSource(id: sourceID), let root = noteRootURL(src) else {
            throw NoteAgentError(message: "note source '\(sourceID)' not found; see sources in list_markdown_notes")
        }
        guard !isMirrorSource(sourceID) else {
            throw NoteAgentError(message: "\(src.name) is a read-only copy from the server here; notes can only be \(verb) on a Mac that has this folder")
        }
        guard src.kind == .workspace || NoteRoot.directoryExists(root.path) else {
            throw NoteAgentError(message: "the folder of note source \(src.name) is not on this Mac")
        }
        return (src, root)
    }

    /// Agent 改名 / 挪目录 / 挪去别的源（MCP `rename_markdown`，`MARKDOWN-NOTES-PLAN.md §15`，用户 2026-11-12）。
    /// `title` / `folder` / `toSource` 为 nil = 不变（目录规则同 `create_markdown`，不在就建；换源时 `folder` 不给 = 新源里同样的相对目录）。
    /// 与上面那个（界面上的「重命名…」）同一个口径——只动这一个文件（指向它的 `[[旧名字]]` 由调用方联动改，`NoteRelink`）；
    /// 区别是错误带英文原因（原样回给 Agent）、能挪目录 / 换源、目标已有时报出那篇的 note_ref。返回新位置；都没变 = 原样返回 `ref`。
    ///
    /// **换源**（内建 `Notes/` ↔ 引用目录，跨文件系统）：先复制到新位置、确认写好了，再把原件**移到废纸篓**（红线 11：先留底再删）；
    /// 原件挪不走就把刚复制的那份删掉（原件还在，等于没动），报错。附件不跟着走（`![[图]]` 按文件名全库找，一般照样显示）。
    ///
    /// 🔴 调用方两件事（同界面那条）：改之前让开着这篇的编辑器先存盘（`MarkdownDocView.flushEditors`）——
    /// 挪走之后它们的自动保存见旧路径上没文件，按规矩不存，最后那几个字就丢了；改完把标签 / 小窗换到新位置
    /// （`ReaderWindowController.noteMoved`），不然它们发现那篇「没了」就关掉。
    func moveNote(_ ref: NoteRef, title: String?, folder: String?, toSource: String? = nil) throws -> NoteRef {
        let (src, root) = try agentWritableRoot(ref.sourceID, verb: "renamed or moved")
        let fm = FileManager.default
        let url = root.appendingPathComponent(ref.relPath)
        guard fm.fileExists(atPath: url.path) else {
            throw NoteAgentError(message: "the file \(src.name)/\(ref.relPath) is not on disk; it may have been moved or deleted")
        }
        let rel: String
        switch MarkdownImport.movedNotePath(from: ref.relPath, title: title, folder: folder) {
        case .failure(let why): throw NoteAgentError(message: why.reason)
        case .success(let r): rel = r
        }
        let targetID = toSource ?? ref.sourceID
        let crossing = targetID != ref.sourceID
        guard rel != ref.relPath || crossing else { return ref }
        let (tsrc, troot) = crossing ? try agentWritableRoot(targetID, verb: "moved") : (src, root)
        let dst = troot.appendingPathComponent(rel)
        // 只改大小写不算撞名（APFS 默认不分大小写，`fileExists` 认的是它自己；`moveItem` 改得了）
        if crossing || rel.lowercased() != ref.relPath.lowercased() {
            if let hit = allNotes.first(where: { $0.ref.sourceID == targetID && $0.ref.relPath.lowercased() == rel.lowercased() }) {
                throw NoteAgentError(message: "a note already exists at \(tsrc.name)/\(hit.ref.relPath) (note_ref \(hit.ref.key)); pick another title or folder")
            }
            guard !fm.fileExists(atPath: dst.path) else {
                throw NoteAgentError(message: "a file already exists at \(tsrc.name)/\(rel); pick another title or folder")
            }
        }
        do {
            try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            if crossing {
                try fm.copyItem(at: url, to: dst)
                // 复制下来的和原件一样长才算写好了；之后再动原件
                let a = (try? fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
                let b = (try? fm.attributesOfItem(atPath: dst.path)[.size] as? NSNumber)?.int64Value
                guard a != nil, a == b else {
                    try? fm.removeItem(at: dst)
                    throw NoteAgentError(message: "the copy in \(tsrc.name) did not come out complete; nothing was changed")
                }
                do { try fm.trashItem(at: url, resultingItemURL: nil) }
                catch {
                    try? fm.removeItem(at: dst)   // 原件还在：把刚复制的那份拿掉，等于没动
                    throw NoteAgentError(message: "could not move the original to the Trash (\(error.localizedDescription)); nothing was changed")
                }
            } else {
                try fm.moveItem(at: url, to: dst)
            }
        } catch let e as NoteAgentError {
            throw e
        } catch {
            throw NoteAgentError(message: "could not move the note: \(error.localizedDescription)")
        }
        DiagLog.ws("[MD] Agent 改名 \(ref.key) → \(targetID):\(rel)")
        if crossing { remapNoteOrder(source: ref.sourceID, remove: [ref.relPath]) { _ in nil } }
        else { remapNoteOrder(source: ref.sourceID) { $0 == ref.relPath ? rel : nil } }
        refreshNotes()
        return NoteRef(sourceID: targetID, relPath: rel)
    }

    /// Agent 给笔记目录改名 / 挪位置（MCP `move_markdown_folder`，`MARKDOWN-NOTES-PLAN.md §16`）：同一个源里整个目录挪走，
    /// 里面的笔记、附件、子目录原样跟着（一个字节不改）。`name` / `parent` 为 nil = 不变；`parent` 空串 = 源根。
    /// 返回新目录与每篇笔记的新旧位置（调用方据此让开着的标签 / 小窗跟过去，同 `moveNote` 的两件事——存盘要在调之前做）。
    func moveNoteFolder(sourceID: String, folder: String, name: String?, parent: String?) throws
        -> (folder: String, moves: [(from: NoteRef, to: NoteRef)]) {
        let (src, root) = try agentWritableRoot(sourceID, verb: "moved")
        let old = folder.split(separator: "/").map(String.init).filter { !$0.isEmpty }.joined(separator: "/")
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard !old.isEmpty, fm.fileExists(atPath: root.appendingPathComponent(old).path, isDirectory: &isDir), isDir.boolValue else {
            throw NoteAgentError(message: "folder '\(folder)' not found in \(src.name)")
        }
        let new: String
        switch MarkdownImport.movedFolderPath(from: old, name: name, parent: parent) {
        case .failure(let why): throw NoteAgentError(message: why.reason)
        case .success(let r): new = r
        }
        guard new != old else { return (old, []) }
        let dst = root.appendingPathComponent(new)
        if new.lowercased() != old.lowercased(), fm.fileExists(atPath: dst.path) {
            throw NoteAgentError(message: "\(src.name)/\(new) already exists; pick another name or parent")
        }
        let prefix = old + "/"
        let inside = allNotes.filter { $0.ref.sourceID == sourceID && $0.ref.relPath.hasPrefix(prefix) }.map(\.ref)
        do {
            try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: root.appendingPathComponent(old), to: dst)
        } catch {
            throw NoteAgentError(message: "could not move the folder: \(error.localizedDescription)")
        }
        func remap(_ p: String) -> String? {
            if p == old { return new }
            return p.hasPrefix(prefix) ? new + "/" + p.dropFirst(prefix.count) : nil
        }
        DiagLog.ws("[MD] Agent 挪目录 \(sourceID):\(old) → \(new)（\(inside.count) 篇）")
        remapNoteOrder(source: sourceID, remap)
        refreshNotes()
        return (new, inside.map { ($0, NoteRef(sourceID: sourceID, relPath: remap($0.relPath) ?? $0.relPath)) })
    }

    /// 删一篇：**进废纸篓**（不是抹掉）。引用源删的是用户自己目录里的原件，调用方必须先问清楚。
    func deleteNote(_ ref: NoteRef) throws {
        try requireWritable(ref.sourceID)
        let url = try noteRoot(ref.sourceID).appendingPathComponent(ref.relPath)
#if os(macOS)
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
#else
        // iOS 没有系统废纸篓可用（工作区在 App 自己的目录里）：挪进源根下的 `.trash`（同 Obsidian；隐藏目录不扫描、不同步）
        let fm = FileManager.default, bin = try noteRoot(ref.sourceID).appendingPathComponent(".trash", isDirectory: true)
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        var to = bin.appendingPathComponent(url.lastPathComponent)
        if fm.fileExists(atPath: to.path) {
            to = bin.appendingPathComponent("\(url.deletingPathExtension().lastPathComponent) \(Int(Date().timeIntervalSince1970)).\(url.pathExtension)")
        }
        try fm.moveItem(at: url, to: to)
#endif
        remapNoteOrder(source: ref.sourceID, remove: [ref.relPath]) { _ in nil }
        refreshNotes()
    }

    /// Agent 删一篇（MCP `delete_markdown`，`MARKDOWN-NOTES-PLAN.md §16`）：同界面上的「移到废纸篓…」，进系统废纸篓、Finder 里能放回；
    /// 错误带英文原因。返回它在废纸篓里的位置。调用方先存盘（`flushEditors`），让废纸篓里那份是最新的。
    func trashNoteForAgent(_ ref: NoteRef) throws -> URL? {
        let (src, root) = try agentWritableRoot(ref.sourceID, verb: "deleted")
        let url = root.appendingPathComponent(ref.relPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw NoteAgentError(message: "the file \(src.name)/\(ref.relPath) is not on disk; it may already be deleted")
        }
        var out: NSURL?
        do { try FileManager.default.trashItem(at: url, resultingItemURL: &out) }
        catch {
            throw NoteAgentError(message: "could not move the note to the Trash: \(error.localizedDescription)")
        }
        DiagLog.ws("[MD] Agent 删笔记 \(ref.key) → 废纸篓")
        remapNoteOrder(source: ref.sourceID, remove: [ref.relPath]) { _ in nil }
        refreshNotes()
        return out as URL?
    }
}
