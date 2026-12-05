import Foundation
import CryptoKit
import UniCore
import UniStore

/// 工作区里的 Markdown 笔记：源（内建 + 引用）、扫描、读写、导入（`MARKDOWN-NOTES-PLAN.md §4/§8`）。
///
/// 这里是**执行层**——碰文件系统、碰库。路径与扫描的纯函数在 `MarkdownImport` / `NoteTree` /
/// `MarkdownLink`（`Packages/UniReaderKit/Tests/UniCoreTests/MarkdownLinkTests.swift` 编的是那三个）。
///
/// 🔴 **文件是真源**（红线 §6）。库里的 `md_doc` 只是**内建源的扫描缓存 + 记「上次打开」**；
/// 引用源（外部目录）里的笔记**一行都不进库**。引用源的列表（`meta.note_sources`）2026-10-29 起跟着工作区同步：
/// 每个目录记几条路径（几台电脑各一条），每台电脑用本机存在的那条（`NoteRoot.localPath`）。
///
/// 🔴 **谁都不许改笔记正文里的 `[[…]]`**（2026-09-20 用户定）。导入 = 整个目录原样复制。
extension WorkspaceManager {

    // MARK: - 源

    /// 全部笔记源：内建的 `Notes/` 永远排第一，后面是用户引用进来的外部目录。
    /// 引用列表存 `meta.note_sources`（在 `MirrorFp.syncedMetaKeys` 白名单里，跟着工作区同步）。
    var noteSources: [NoteRoot] {
        [NoteRoot.workspaceRoot(name: L("Notes"))] + referencedNoteSources
    }

    var referencedNoteSources: [NoteRoot] {
        guard let s = store?.meta("note_sources"), let data = s.data(using: .utf8),
              let list = try? JSONDecoder().decode([NoteRoot].self, from: data) else { return [] }
        return list.filter { $0.kind == .reference }
    }

    func noteSource(id: String) -> NoteRoot? { noteSources.first { $0.id == id } }

    /// 引用一个外部目录（不复制，直接在那儿编辑）。已经引用过的同一个目录（任何一条路径相同）→ 原样返回，不重复加。
    @discardableResult
    func addReferencedNotesFolder(_ url: URL) -> NoteRoot? {
        guard let store else { return nil }
        let path = url.standardizedFileURL.path
        if let hit = referencedNoteSources.first(where: { $0.paths.contains(path) }) { return hit }
        guard !isInsideWorkspace(path) else { return nil }
        var list = referencedNoteSources
        list.append(NoteRoot(id: UUID().uuidString, kind: .reference, paths: [path],
                             name: url.lastPathComponent))
        saveReferencedSources(list, store: store)
        refreshNotes()
        return list.last
    }

    /// 引用工作区自己里面的目录没有意义（那就是内建源）。
    private func isInsideWorkspace(_ path: String) -> Bool {
        guard let folder else { return false }
        let ws = folder.standardizedFileURL.path
        return path == ws || path.hasPrefix(ws + "/")
    }

    enum AddLocationResult { case added, alreadyThere, insideWorkspace, usedByOther(String) }

    /// 给一个引用目录加一条**这台电脑上**的路径（同一份笔记由外部工具同步过来，在这台电脑上的位置不同）。
    /// 加在最前面：这台电脑上要是有好几条都在，用刚选的这条。
    @discardableResult
    func addReferencedNotesLocation(id: String, url: URL) -> AddLocationResult {
        guard let store else { return .alreadyThere }
        let path = url.standardizedFileURL.path
        guard !isInsideWorkspace(path) else { return .insideWorkspace }
        var list = referencedNoteSources
        guard let i = list.firstIndex(where: { $0.id == id }) else { return .alreadyThere }
        if let other = list.first(where: { $0.id != id && $0.paths.contains(path) }) { return .usedByOther(other.name) }
        if list[i].paths.first == path { return .alreadyThere }
        list[i].paths.removeAll { $0 == path }
        list[i].paths.insert(path, at: 0)
        list[i].path = path
        saveReferencedSources(list, store: store)
        refreshNotes()
        return .added
    }

    /// 去掉一个引用目录的某条路径（只是不再记它，目录本身一个字节都不动）。至少留一条。
    func removeReferencedNotesLocation(id: String, path: String) {
        guard let store else { return }
        var list = referencedNoteSources
        guard let i = list.firstIndex(where: { $0.id == id }), list[i].paths.count > 1 else { return }
        list[i].paths.removeAll { $0 == path }
        list[i].path = list[i].paths.first ?? ""
        saveReferencedSources(list, store: store)
        refreshNotes()
    }

    /// 取消引用。**只是不再列出来，外部目录一个字节都不动。**
    func removeReferencedNotesFolder(id: String) {
        guard let store else { return }
        saveReferencedSources(referencedNoteSources.filter { $0.id != id }, store: store)
        refreshNotes()
    }

    func renameReferencedNotesFolder(id: String, name: String) {
        guard let store, let clean = name.trimmed.nonEmpty else { return }
        var list = referencedNoteSources
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        list[i].name = clean
        saveReferencedSources(list, store: store)
        refreshNotes()
    }

    private func saveReferencedSources(_ list: [NoteRoot], store: LibraryStore) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]   // 同 `MirrorDiff.mergeNoteSources` 的写法
        let data = (try? enc.encode(list)) ?? Data("[]".utf8)
        try? store.setMeta("note_sources", String(data: data, encoding: .utf8) ?? "[]")
    }

    // MARK: - 扫描

    func noteRootURL(_ source: NoteRoot) -> URL? { source.rootURL(workspace: folder) }
    /// 笔记源里某个文件（笔记 / 图片）的完整路径；源已移除时 nil。
    func noteFileURL(_ ref: NoteRef) -> URL? {
        noteSource(id: ref.sourceID).flatMap { noteRootURL($0) }?.appendingPathComponent(ref.relPath)
    }

    /// 这个源现在读的是服务器镜像（只读）？
    func isMirrorSource(_ sourceID: String) -> Bool {
        noteSource(id: sourceID)?.mirrorURL(workspace: folder) != nil
    }

    /// 镜像里的笔记不许改：返回 true 时调用方不要写（并已把原因放进 `lastError`）。
    private func rejectMirrorWrite(_ sourceID: String) -> Bool {
        guard isMirrorSource(sourceID) else { return false }
        lastError = L("This folder is a read-only copy from the server. Edit it on a Mac that has the folder.")
        return true
    }

    func noteURL(_ ref: NoteRef) -> URL? {
        guard let src = noteSource(id: ref.sourceID), let root = noteRootURL(src) else { return nil }
        return root.appendingPathComponent(ref.relPath)
    }

    /// 重扫全部源，刷新 `noteTrees` / `markdownDocs` / `[[…]]` 索引。
    ///
    /// 内建源顺手与 `md_doc` 对账（文件多了就补行、没了就删行）——那张表是**缓存**，以文件为准。
    /// 引用源不落库。
    func refreshNotes() {
        Probe.hit("ws.refreshNotes")   // 重扫一遍笔记目录（贵：遍历所有笔记源 + 与库对账）
        guard folder != nil else {
            noteTrees = []
            markdownDocs = []
            wiki.update(index: NoteIndex())
            noteBaseIndex = NoteIndex()
            noteSignature = []
            noteWatcher = nil
            return
        }
        var trees: [NoteTreeSection] = []
        var index = NoteIndex()
        var wsItems: [NoteItem] = []

        let scan = scanNoteSources()
        for s in scan {
            var items: [NoteItem] = []
            var images: [NoteRef] = []
            for (url, rel) in s.files {
                if MarkdownImport.isMarkdown(url) {
                    let item = NoteItem(ref: NoteRef(sourceID: s.source.id, relPath: rel))
                    items.append(item)
                    index.add(note: item)
                } else {
                    index.addFile(relPath: rel, url: url)     // 附件：`![[attachments/图.png]]` 按它找
                    let ref = NoteRef(sourceID: s.source.id, relPath: rel)
                    if ref.isImage { images.append(ref) }      // 侧栏也列出来（点了快速查看）
                }
            }
            if s.source.kind == .workspace { wsItems = items }
            // 空目录也要进树（用户要往里加笔记），所以除了笔记还要把子目录清单一起给它
            trees.append(NoteTreeSection(source: s.source,
                                         root: NoteFolder.build(items, images: images, dirs: s.dirs, rootName: s.source.name)))
        }
        noteSignature = Self.noteSignature(of: scan)
        updateNoteWatcher(roots: scan.map(\.root))

        // 内建源与库对账（缓存）：补上新文件、删掉已经不在的行；`last_opened_at` 保留。
        if let store {
            let rows = (try? store.allMarkdownDocs()) ?? []
            let byPath = Dictionary(rows.map { ($0.relPath, $0) }, uniquingKeysWith: { a, _ in a })
            for item in wsItems where byPath[item.ref.relPath] == nil {
                _ = try? store.addMarkdownDoc(id: UUID().uuidString, title: item.title,
                                              relPath: item.ref.relPath)
            }
            let live = Set(wsItems.map { $0.ref.relPath })
            for row in rows where !live.contains(row.relPath) {
                try? store.deleteMarkdownDoc(id: row.id)
            }
            markdownDocs = (try? store.allMarkdownDocs()) ?? []
            let cache = Dictionary(markdownDocs.map { ($0.relPath, $0) }, uniquingKeysWith: { a, _ in a })
            for t in trees where t.source.kind == .workspace { t.root.fill(from: cache) }
        }

        // 侧栏拖出来的手动顺序（`SIDEBAR-DRAG-PLAN.md`）：没拖过的目录照旧按名字
        let order = noteOrder
        for t in trees { if let o = order[t.source.id] { t.root.applyNoteOrder(o) } }
        noteTrees = trees
        index.setDocuments(documents.map { ($0.id, $0.title) })   // `[[书名]]` / `[[书名#page=N]]`（`KNOWLEDGE-LINKS-PLAN.md`）
        noteBaseIndex = index
        registerAliases(into: &index, trees: trees)
        wiki.update(index: index)
    }

    /// 一个源扫出来的东西：文件（绝对路径 + 源内相对路径）与全部子目录（相对路径）。
    struct NoteSourceScan {
        var source: NoteRoot
        var root: URL
        var files: [(url: URL, rel: String)]
        var dirs: [String]
    }

    /// 把全部源的目录走一遍（只列文件和目录，**不读正文**）。
    func scanNoteSources() -> [NoteSourceScan] {
        noteSources.compactMap { src in
            guard let root = noteRootURL(src) else { return nil }
            let files = MarkdownImport.walk(root).map { ($0, MarkdownImport.relativePath(of: $0, under: root)) }
            return NoteSourceScan(source: src, root: root, files: files, dirs: MarkdownImport.walkDirs(root))
        }
    }

    /// 结构指纹：哪些源、各有哪些文件和目录。两次一样 = 侧栏的树不用动。
    static func noteSignature(of scan: [NoteSourceScan]) -> Set<String> {
        var out = Set<String>()
        for s in scan {
            out.insert("s\u{1}\(s.source.id)\u{1}\(s.source.name)")
            for f in s.files { out.insert("f\u{1}\(s.source.id)\u{1}\(f.rel)") }
            for d in s.dirs { out.insert("d\u{1}\(s.source.id)\u{1}\(d)") }
        }
        return out
    }

    // MARK: - 盯外部改动（外部编辑器改正文 / 在 Finder 里增删改名）

    /// 按当前各源的根目录（重）建监听；根没变就什么都不做。不存在的目录不盯
    /// （内建 `Notes/` 第一次新建 / 导入笔记时才建出来，那两条路都会再调 `refreshNotes()`）。
    private func updateNoteWatcher(roots: [URL]) {
        let fm = FileManager.default
        let paths = roots.filter { fm.fileExists(atPath: $0.path) }
            .map { NoteFileWatcher.canonicalPath($0) }.sorted()
        if noteWatcher?.paths == paths { return }
        noteWatcher = nil
        noteWatcher = NoteFileWatcher(paths: paths) { [weak self] changed in
            MainActor.assumeIsolated { self?.noteFilesChanged(changed) }
        }
    }

    /// 一批文件事件：
    ///  · 目录结构变了（加 / 删 / 改名，含引用的外部目录）→ 整个 `refreshNotes()`，侧栏跟着变；
    ///  · 只是正文被外面改了 → 只重登 `[[名字|别名]]` 的别名（不重建侧栏）；
    ///  · 两种情况都发 `.markdownNotesChangedOnDisk`，开着的那篇自己去读新内容。
    /// 自己存盘引起的事件（内容与 `selfWrittenNotes` 相同、`.part` 临时文件）一概不理——
    /// 否则打字时每 0.8 秒一次自动保存就会重扫一遍目录。
    private func noteFilesChanged(_ paths: [String]) {
        guard folder != nil else { return }
        var external: [String] = []
        var changedNotes = Set<String>()
        for p in paths {
            let name = (p as NSString).lastPathComponent
            if name.hasPrefix(".") || name.hasSuffix(".part") { continue }
            let url = URL(fileURLWithPath: p)
            if MarkdownImport.isMarkdown(url) {
                if let mine = selfWrittenNotes[p], MarkdownImport.readText(url) == mine { continue }
                changedNotes.insert(p)
            }
            external.append(p)
        }
        guard !external.isEmpty else { return }

        let scan = scanNoteSources()
        if Self.noteSignature(of: scan) != noteSignature {
            wsLog("[MD] 笔记目录有外部变动，重扫（\(external.count) 个路径）")
            refreshNotes()
        } else if !changedNotes.isEmpty {
            var index = noteBaseIndex
            registerAliases(into: &index, trees: noteTrees)
            wiki.update(index: index)
        }
        if !changedNotes.isEmpty {
            NotificationCenter.default.post(name: .markdownNotesChangedOnDisk, object: self,
                                            userInfo: ["paths": changedNotes])
        }
    }

    /// 扫一遍全部正文，把每条 `[[名字|别名]]` 的**别名**登记到它指的那篇上。
    ///
    /// 🔴 少了这一步，所有带别名的链接在 App 里都是灰的、点不动——引擎把竖线后面那段当 id 递给
    /// `resolve()`，真名它自己留着（详见 `NoteIndex.aliases`）。用户 2026-09-20 的 vault 里
    /// 47 条链接有 36 条带竖线。
    ///
    /// ⚠️ 代价是**要把每篇正文读一遍**。放在建完名字索引之后（否则 `[[名字|别名]]` 的名字还查不到）。
    /// 现在是同步读：几百篇没问题，上万篇的 vault 会慢，那时再加「按修改时间缓存」这一层。
    private func registerAliases(into index: inout NoteIndex, trees: [NoteTreeSection]) {
        for section in trees {
            guard let root = noteRootURL(section.source) else { continue }
            for item in section.root.allNotes {
                guard let text = MarkdownImport.readText(root.appendingPathComponent(item.ref.relPath)),
                      text.contains("[[") else { continue }
                for pair in MarkdownLink.wikiAliases(text) {
                    guard let t = index.target(for: pair.head) else { continue }
                    index.addAlias(pair.alias, target: t)
                }
            }
        }
    }

    /// 全部笔记的平铺清单（侧栏之外的地方用：标签标题、deep link 查找）。
    var allNotes: [NoteItem] { noteTrees.flatMap { $0.root.allNotes } }

    func note(ref: NoteRef) -> NoteItem? { allNotes.first { $0.ref == ref } }

    /// `unireader://…&md=` 的两种写法：库里那行的 UUID，或 `<源 id>:<相对路径>`。
    /// 按「一串东西」找笔记。认三种写法，按这个顺序：
    ///  ① `<源 id>:<源内相对路径>`（`NoteRef.key`，我们自己拼链接时用）；
    ///  ② 库里那行的 UUID（`unireader://…&md=<uuid>`）；
    ///  ③ 🔴 **笔记名字**——引擎点 `[[…]]` 回调给的就是文件里写的那个名字。
    ///     因为我们不往文件里写 id，`styleWikiLink` 里 `.link = linkID ?? nodeName` 取的永远是后者；
    ///     不认这一种，点链接就会静悄悄什么都不发生（2026-09-20 用户连报两次）。
    func note(key: String) -> NoteItem? {
        if let r = NoteRef(key: key), let hit = note(ref: r) { return hit }
        if let hit = allNotes.first(where: { $0.rowID == key }) { return hit }
        if let r = wiki.note(for: key), let hit = note(ref: r) { return hit }
        return nil
    }

    /// 点了一个 `[[…]]`（引擎回调给的是文件里写的那一串）→ 指到哪：笔记 / 书 / 书的某页（`KNOWLEDGE-LINKS-PLAN.md`）。
    /// 先按 `[[…]]` 的规矩认（带 `#page=` 的先当书），再退回 `note(key:)` 认 note key / 库行 UUID。
    func linkTarget(_ raw: String) -> LinkTarget? {
        if let t = wiki.target(for: raw) { return t }
        return note(key: raw).map { .note($0.ref) }
    }

    // MARK: - 正文

    /// 读正文。文件不在（被手动删了 / 引用的盘没挂上）→ nil。
    func noteBody(_ ref: NoteRef) -> String? {
        noteURL(ref).flatMap { MarkdownImport.readText($0) }
    }

    /// 存正文。**只写文件**——内建源顺手打一下 `updated_at`（引用源没有库行）。
    @discardableResult
    func saveNoteBody(_ ref: NoteRef, text: String) -> Bool {
        guard !rejectMirrorWrite(ref.sourceID), let url = noteURL(ref) else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            // 记下自己写的内容：稍后这次写入的文件事件回来，内容一样就知道不是外部改的
            selfWrittenNotes[NoteFileWatcher.canonicalPath(url)] = text
            try MarkdownImport.writeAtomically(text, to: url)
            // 🔴 **不调 `refreshNotes()`**：这里只有正文变了，而自动保存是打字时每 0.8 秒一次
            //    ——重扫一遍目录 + 侧栏整棵树重建，代价完全不对等。
            if ref.sourceID == NoteRoot.workspaceID,
               let row = markdownDocs.first(where: { $0.relPath == ref.relPath }) {
                try? store?.touchMarkdownDoc(id: row.id)
            }
            // 同一篇可能同时开在标签页和笔记小窗里：告诉其余编辑器换成这一版
            NotificationCenter.default.post(name: .markdownNoteSavedInApp, object: self,
                                            userInfo: ["key": ref.key, "text": text])
            return true
        } catch {
            lastError = "\(error)"
            wsLog("[MD] 存正文失败 \(ref.key): \(error)")
            return false
        }
    }

    func noteWasOpened(_ ref: NoteRef) {
        guard ref.sourceID == NoteRoot.workspaceID,
              let row = markdownDocs.first(where: { $0.relPath == ref.relPath }) else { return }
        try? store?.updateMarkdownLastOpened(id: row.id)
    }

    // MARK: - 增删改

    /// 新建一篇空笔记（默认落在内建源根目录；`subdir` 给相对源根的子目录）。
    @discardableResult
    func createNote(title: String, in sourceID: String = NoteRoot.workspaceID,
                    folder subdir: String = "") -> NoteRef? {
        guard !rejectMirrorWrite(sourceID), let src = noteSource(id: sourceID), let root = noteRootURL(src) else { return nil }
        let clean = title.trimmed.nonEmpty ?? L("Untitled Note")
        var used = Set(allNotes.filter { $0.ref.sourceID == sourceID }.map { $0.ref.relPath.lowercased() })
        let rel = MarkdownImport.availablePath(
            [subdir.trimmed.nonEmpty, MarkdownImport.safeFileName(clean) + ".md"]
                .compactMap { $0 }.joined(separator: "/"), used: &used)
        do {
            let url = root.appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try MarkdownImport.writeAtomically("", to: url)
            refreshNotes()
            return NoteRef(sourceID: sourceID, relPath: rel)
        } catch {
            lastError = "\(error)"
            return nil
        }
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
        lastError = nil
        guard let src = noteSource(id: sourceID), let root = noteRootURL(src) else {
            throw NoteAgentError(message: "note source '\(sourceID)' not found; see sources in list_markdown_notes")
        }
        guard !rejectMirrorWrite(sourceID) else {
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
            lastError = "\(error)"
            throw NoteAgentError(message: "could not write the note: \(error.localizedDescription)")
        }
        refreshNotes()
        return NoteRef(sourceID: sourceID, relPath: rel)
    }

    /// 新建一个空文件夹（`parent` 给相对源根的上级目录，空 = 源根）。撞名加 ` 2`、` 3`（同 Finder「新建文件夹」）。
    /// 返回新目录相对源根的路径；失败 = nil（原因在 `lastError`）。
    ///
    /// 空目录本来就会进侧栏的树（`refreshNotes` 把子目录清单一起交给 `NoteFolder.build`），所以建完重扫一遍就出来了。
    /// ⚠️ 同步（离线镜像 / 服务器）只认文件：空文件夹不会出现在别的设备上，放进第一篇笔记之后才跟过去。
    @discardableResult
    func createNoteFolder(named name: String, in sourceID: String = NoteRoot.workspaceID,
                          parent: String = "") -> String? {
        lastError = nil   // 调用方拿 nil 时看它说原因，别留着上一回的
        guard !rejectMirrorWrite(sourceID), let src = noteSource(id: sourceID), let root = noteRootURL(src) else { return nil }
        let base = MarkdownImport.safeFileName(name.trimmed.nonEmpty ?? L("Untitled Folder"))
        // 点开头的目录扫描时一律跳过（`walkDirs`），`trash` 也是——建了也看不见，直接拒绝
        guard !base.hasPrefix("."), base.lowercased() != "trash" else {
            lastError = L("Folder names can’t start with a dot or be “trash”.")
            return nil
        }
        let dirRel = parent.trimmed
        let dir = dirRel.isEmpty ? root : root.appendingPathComponent(dirRel, isDirectory: true)
        let fm = FileManager.default
        // 上级得在：引用目录在这台电脑上不在时 `noteRootURL` 给的是别台电脑的路径，别顺手在本机建出一串目录来。
        // 内建 `Notes/` 一篇笔记都没有时可能还没建出来，那个例外
        guard NoteRoot.directoryExists(dir.path) || (src.kind == .workspace && dirRel.isEmpty) else {
            lastError = L("That folder is not on this Mac.")
            return nil
        }
        // 同级里已有的名字（文件和目录都算，不分大小写——APFS 默认不分）
        let used = Set(((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).map { $0.lowercased() })
        var pick = base
        var n = 2
        while used.contains(pick.lowercased()) { pick = "\(base) \(n)"; n += 1 }
        let rel = dirRel.isEmpty ? pick : dirRel + "/" + pick
        do {
            try fm.createDirectory(at: root.appendingPathComponent(rel, isDirectory: true), withIntermediateDirectories: true)
            refreshNotes()
            return rel
        } catch {
            lastError = "\(error)"
            return nil
        }
    }

    /// 改名 = **改文件名**（标题就是文件名，Obsidian 的惯例）。
    ///
    /// 指向它的 `[[旧名字]]` 由调用方改完之后联动改成新名字（`NoteRelink`，用户 2026-11-17 定；此前是断链不修）。
    /// 调用方：改之前 `MarkdownDocView.flushEditors`、改完 `ReaderWindowController.noteMoved`（见 `moveNote` 的注释）。
    @discardableResult
    func renameNote(_ ref: NoteRef, to title: String) -> NoteRef? {
        guard !rejectMirrorWrite(ref.sourceID), let url = noteURL(ref), let clean = title.trimmed.nonEmpty,
              let root = noteSource(id: ref.sourceID).flatMap({ noteRootURL($0) }) else { return nil }
        let ext = url.pathExtension.nonEmpty ?? "md"
        let newRel = [ref.folder.nonEmpty, MarkdownImport.safeFileName(clean) + "." + ext]
            .compactMap { $0 }.joined(separator: "/")
        guard newRel != ref.relPath else { return ref }
        let dst = root.appendingPathComponent(newRel)
        // 只改大小写（`abc` → `ABC`）：APFS 默认不分大小写，`fileExists` 认的是它自己，不算撞名（`moveItem` 改得了）
        guard newRel.lowercased() == ref.relPath.lowercased() || !FileManager.default.fileExists(atPath: dst.path) else {
            lastError = L("A note with that name already exists in this folder.")
            return nil
        }
        do {
            try FileManager.default.moveItem(at: url, to: dst)
            remapNoteOrder(source: ref.sourceID) { $0 == ref.relPath ? newRel : nil }   // 侧栏里还在原来的位置
            refreshNotes()
            return NoteRef(sourceID: ref.sourceID, relPath: newRel)
        } catch {
            lastError = "\(error)"
            return nil
        }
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
                wsLog("[MD] 粘贴的图片存不进 \(dir.path)：\(error.localizedDescription)")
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
        guard !rejectMirrorWrite(sourceID) else {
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
        lastError = nil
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
            lastError = "\(error)"
            throw NoteAgentError(message: "could not move the note: \(error.localizedDescription)")
        }
        wsLog("[MD] Agent 改名 \(ref.key) → \(targetID):\(rel)")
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
        lastError = nil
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
            lastError = "\(error)"
            throw NoteAgentError(message: "could not move the folder: \(error.localizedDescription)")
        }
        func remap(_ p: String) -> String? {
            if p == old { return new }
            return p.hasPrefix(prefix) ? new + "/" + p.dropFirst(prefix.count) : nil
        }
        wsLog("[MD] Agent 挪目录 \(sourceID):\(old) → \(new)（\(inside.count) 篇）")
        remapNoteOrder(source: sourceID, remap)
        refreshNotes()
        return (new, inside.map { ($0, NoteRef(sourceID: sourceID, relPath: remap($0.relPath) ?? $0.relPath)) })
    }

    /// 删一篇：**进废纸篓**（不是抹掉）。引用源删的是用户自己目录里的原件，调用方必须先问清楚。
    func deleteNote(_ ref: NoteRef) {
        guard !rejectMirrorWrite(ref.sourceID), let url = noteURL(ref) else { return }
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        } catch {
            lastError = "\(error)"
            return
        }
        remapNoteOrder(source: ref.sourceID, remove: [ref.relPath]) { _ in nil }
        refreshNotes()
    }

    /// Agent 删一篇（MCP `delete_markdown`，`MARKDOWN-NOTES-PLAN.md §16`）：同界面上的「移到废纸篓…」，进系统废纸篓、Finder 里能放回；
    /// 错误带英文原因。返回它在废纸篓里的位置。调用方先存盘（`flushEditors`），让废纸篓里那份是最新的。
    func trashNoteForAgent(_ ref: NoteRef) throws -> URL? {
        lastError = nil
        let (src, root) = try agentWritableRoot(ref.sourceID, verb: "deleted")
        let url = root.appendingPathComponent(ref.relPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw NoteAgentError(message: "the file \(src.name)/\(ref.relPath) is not on disk; it may already be deleted")
        }
        var out: NSURL?
        do { try FileManager.default.trashItem(at: url, resultingItemURL: &out) }
        catch {
            lastError = "\(error)"
            throw NoteAgentError(message: "could not move the note to the Trash: \(error.localizedDescription)")
        }
        wsLog("[MD] Agent 删笔记 \(ref.key) → 废纸篓")
        remapNoteOrder(source: ref.sourceID, remove: [ref.relPath]) { _ in nil }
        refreshNotes()
        return out as URL?
    }

    // MARK: - 导入（把一个现有笔记目录**复制**进工作区）

    struct MarkdownImportReport {
        var folderName = ""
        var notes = 0
        var files = 0
        /// 正文里 `[[…]]` 指到的名字里，导完之后仍然解析不到的那些。
        var unresolved: [String] = []
        var failed: [(path: String, reason: String)] = []
        /// `Notes/` 下已有同名目录、合并进去了。
        var merged = false
        /// 合并时内容没变、没动的文件数。
        var unchanged = 0
        /// 合并时内容不同、旧的先进废纸篓再覆盖的文件（相对导入目录）。
        var replaced: [String] = []
        /// 目录外（vault 别处）一起搬进来的图片数。
        var externalImages = 0
        /// 正文里引用了、哪儿都找不到的图片。
        var missingImages: [String] = []
        var isEmpty: Bool { notes == 0 && unchanged == 0 && failed.isEmpty }
    }

    /// 把一个目录**整个复制**进 `Notes/<目录名>/`，一个字节都不改（红线：`[[…]]` 不许动）。
    /// 附件跟着原相对路径一起进来，所以 `![[attachments/图.png]]` 照样能显示。
    /// 选的是 vault 里的子目录时，笔记引用到的 vault 别处的图片按 vault 内相对路径一起搬进来；
    /// `Notes/` 下已有同名目录就合并进去（内容不同的旧文件先进废纸篓再覆盖）。2026-11-17 用户定。
    /// `folderName`：放进 `Notes/` 用的目录名，nil = 选中目录自己的名字（「转为导入」传引用源的显示名）。
    @discardableResult
    func importMarkdown(from sourceDir: URL, folderName: String? = nil) throws -> MarkdownImportReport {
        guard let folder else { throw MarkdownError.noWorkspace }
        let src = sourceDir.standardizedFileURL
        if src.path == folder.standardizedFileURL.path
            || src.path.hasPrefix(folder.standardizedFileURL.path + "/") {
            throw MarkdownError.sourceInsideWorkspace
        }
        let notesRoot = folder.appendingPathComponent(NoteRoot.workspaceDir, isDirectory: true)
        let fm = FileManager.default
        let existing = (try? fm.contentsOfDirectory(atPath: notesRoot.path)) ?? []
        let want = MarkdownImport.safeFileName(folderName?.trimmed.nonEmpty ?? src.lastPathComponent)
        // 已有同名**目录**（不分大小写，沿用它原来的写法）→ 合并；同名的是文件 → 照旧避让成 `-2`
        let sameDir = existing.first { e in
            var d: ObjCBool = false
            return e.lowercased() == want.lowercased()
                && fm.fileExists(atPath: notesRoot.appendingPathComponent(e).path, isDirectory: &d) && d.boolValue
        }
        let name: String
        if let sameDir {
            name = sameDir
        } else {
            var used = Set(existing.map { $0.lowercased() })
            name = MarkdownImport.availablePath(want, used: &used)
        }

        var report = MarkdownImportReport(folderName: name)
        report.merged = sameDir != nil
        let images = MarkdownImport.externalImages(in: src, vault: MarkdownImport.vaultRoot(containing: src))
        let out = try MarkdownImport.copyTree(from: src, to: notesRoot.appendingPathComponent(name), extra: images.extra)
        report.files = out.files
        report.notes = out.notes
        report.unchanged = out.unchanged
        report.replaced = out.replaced
        report.failed = out.failed.map { (path: $0.0, reason: $0.1) }
        report.externalImages = images.extra.count
        report.missingImages = images.missing

        refreshNotes()
        report.unresolved = unresolvedLinks(underPrefix: name)
        wsLog("[MD] 导入「\(name)」\(report.merged ? "（合并）" : "")：\(report.notes) 篇、\(report.files) 个文件、"
              + "未变 \(report.unchanged)、覆盖 \(report.replaced.count)、目录外图片 \(report.externalImages)、"
              + "缺图 \(report.missingImages.count)、\(report.unresolved.count) 个链接没解析到")
        return report
    }

    // MARK: - 引用转为导入

    /// 把一个引用目录**转为导入**（2026-11-18 用户要的）：整个目录复制进 `Notes/<显示名>/`（同「导入笔记目录…」，
    /// 同名目录合并、目录外图片一起搬、一个字节不改），**全部复制成功**才取消引用；有失败的就留着引用，原样报告。
    ///
    /// - 外部原目录一个字节都不动（不删、不进废纸篓）——它是用户自己的，转完之后两边各是各的。
    /// - 本机没有这个目录、只有服务器镜像时，从镜像复制（那就是服务器上最新的一份）。
    /// - 侧栏手动顺序跟过去；返回每篇笔记的新旧位置，调用方据此让开着的标签 / 小窗跟过去
    ///   （🔴 同 `moveNote` 的两件事：调之前先存盘 `MarkdownDocView.flushEditors(inSource:)`，调完同步调 `noteMoved`）。
    /// - 引用源列表跟着工作区同步（§10），别的电脑同步之后也不再引用、改看导进来的这份。
    func convertReferenceToImported(id: String) throws
        -> (report: MarkdownImportReport, converted: Bool, moves: [(from: NoteRef, to: NoteRef)]) {
        lastError = nil
        guard let store else { throw MarkdownError.noWorkspace }
        guard let source = referencedNoteSources.first(where: { $0.id == id }) else { throw MarkdownError.notReferenced }
        guard let root = noteRootURL(source), NoteRoot.directoryExists(root.path) else { throw MarkdownError.referenceNotHere }
        let before = allNotes.filter { $0.ref.sourceID == id }.map(\.ref)
        let report = try importMarkdown(from: root, folderName: source.name)
        guard report.failed.isEmpty else {
            wsLog("[MD] 引用转导入「\(source.name)」：\(report.failed.count) 个文件没复制成功，保留引用")
            return (report, false, [])
        }
        let name = report.folderName
        moveNoteOrderIntoNotes(source: id, folder: name)
        saveReferencedSources(referencedNoteSources.filter { $0.id != id }, store: store)
        refreshNotes()
        wsLog("[MD] 引用转导入「\(source.name)」→ Notes/\(name)：\(report.notes) 篇，已取消引用")
        let moves = before.map { ($0, NoteRef(sourceID: NoteRoot.workspaceID, relPath: name + "/" + $0.relPath)) }
        return (report, true, moves)
    }

    /// 刚导进来那批笔记里，指不到任何一篇的 `[[名字]]`（导入报告用；**不改正文**，只是告诉用户）。
    private func unresolvedLinks(underPrefix prefix: String) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for item in allNotes where item.ref.sourceID == NoteRoot.workspaceID
            && item.ref.relPath.hasPrefix(prefix + "/") {
            guard let text = noteBody(item.ref) else { continue }
            for name in MarkdownLink.wikiReferences(text) where wiki.target(for: name) == nil {   // 书名也算接上了
                let k = name.trimmed
                if !k.isEmpty, seen.insert(k).inserted { out.append(k) }
            }
        }
        return out
    }

    enum MarkdownError: LocalizedError {
        case noWorkspace
        case sourceInsideWorkspace
        case notReferenced
        case referenceNotHere

        var errorDescription: String? {
            switch self {
            case .noWorkspace: return L("No workspace is open.")
            case .sourceInsideWorkspace: return L("That folder is already inside this workspace.")
            case .notReferenced: return L("That folder is no longer referenced.")
            case .referenceNotHere: return L("This folder is not on this Mac and has no copy from the server.")
            }
        }
    }
}

/// 侧栏一段 = 一个源 + 它的目录树。
struct NoteTreeSection {
    var source: NoteRoot
    var root: NoteFolder
}

extension NoteFolder {
    /// 树里的全部笔记（含子目录）。
    var allNotes: [NoteItem] { notes + folders.flatMap { $0.allNotes } }

    /// 把库里那行的 UUID / 上次打开补进内存条目（只有内建源有）。
    func fill(from cache: [String: LibMarkdownDoc]) {
        fillNotes(cache)
        for f in folders { f.fill(from: cache) }
    }
}

extension Notification.Name {
    /// 笔记文件被外部改了（`object` = 那个 `WorkspaceManager`，`userInfo["paths"]` = `Set<String>`，
    /// `NoteFileWatcher.canonicalPath` 口径）。开着的 `MarkdownDocView` 听它重读正文。
    static let markdownNotesChangedOnDisk = Notification.Name("UniReader.markdownNotesChangedOnDisk")
    /// App 里存了某篇笔记（`object` = `WorkspaceManager`，`userInfo["key"]` = `NoteRef.key`，`["text"]` = 正文）。
    /// 同一篇开在别的编辑器里（标签页 / 笔记小窗）的据此同步。
    static let markdownNoteSavedInApp = Notification.Name("UniReader.markdownNoteSavedInApp")
}
