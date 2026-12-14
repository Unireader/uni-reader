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

    func saveReferencedSources(_ list: [NoteRoot], store: LibraryStore) {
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

    /// 镜像里的笔记不许改：要写之前先过这一道。
    func requireWritable(_ sourceID: String) throws {
        if isMirrorSource(sourceID) { throw WorkspaceError.readOnlyMirror }
    }

    /// 笔记源与它在这台电脑上的根目录；源不在（被移除了）抛错。
    func noteRoot(_ sourceID: String) throws -> URL {
        guard let src = noteSource(id: sourceID), let root = noteRootURL(src) else {
            throw WorkspaceError.invalid(L("That folder is not on this Mac."))
        }
        return root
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
        Probe.hit(.wsRefreshNotes)   // 重扫一遍笔记目录（贵：遍历所有笔记源 + 与库对账）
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
    ///  · 两种情况都发 `.notesChangedOnDisk`，开着的那篇自己去读新内容。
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
            DiagLog.ws("[MD] 笔记目录有外部变动，重扫（\(external.count) 个路径）")
            refreshNotes()
        } else if !changedNotes.isEmpty {
            var index = noteBaseIndex
            registerAliases(into: &index, trees: noteTrees)
            wiki.update(index: index)
        }
        if !changedNotes.isEmpty {
            emit(.notesChangedOnDisk(paths: changedNotes))
        }
    }

    /// 每篇笔记 frontmatter 里的 `aliases:` 登记成别名（决策 7，`NoteIndex.addFrontmatterAliases`）：`[[别名]]` 解析到那篇。
    /// 放在建完名字索引之后（真名优先）。只读每篇开头那段 frontmatter（`MarkdownImport.readFrontmatter`），不读正文。
    /// 2026-12-06 之前这里整篇读正文、登记 `[[名字|显示文字]]` 竖线后面那段——那是给旧引擎打的补丁，清理方案第 59 项删了。
    private func registerAliases(into index: inout NoteIndex, trees: [NoteTreeSection]) {
        for section in trees {
            guard let root = noteRootURL(section.source) else { continue }
            for item in section.root.allNotes {
                guard let head = MarkdownImport.readFrontmatter(root.appendingPathComponent(item.ref.relPath)) else { continue }
                index.addFrontmatterAliases(head, of: item.ref)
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
    ///  ③ 🔴 **笔记名字**——文件里写的 `[[…]]` 那一串（不往文件里写 id）；不认这一种，按名字找就静悄悄什么都不发生（2026-09-20 用户连报两次）。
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

    /// 存正文。**只写文件**——内建源顺手打一下 `updated_at`（引用源没有库行）。写不进去（盘满、没权限）抛错，
    /// 编辑区据此留着没存的正文、在窗格顶上提示并给「重试」（`MarkdownDocView`）。
    func saveNoteBody(_ ref: NoteRef, text: String) throws {
        try requireWritable(ref.sourceID)
        guard let url = noteURL(ref) else { throw WorkspaceError.invalid(L("That folder is not on this Mac.")) }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            // 记下自己写的内容：稍后这次写入的文件事件回来，内容一样就知道不是外部改的
            selfWrittenNotes[NoteFileWatcher.canonicalPath(url)] = text
            try MarkdownImport.writeAtomically(text, to: url)
        } catch {
            DiagLog.ws("[MD] 存正文失败 \(ref.key): \(error)")
            throw error
        }
        // 🔴 **不调 `refreshNotes()`**：这里只有正文变了，而自动保存是打字时每 0.8 秒一次
        //    ——重扫一遍目录 + 侧栏整棵树重建，代价完全不对等。
        if ref.sourceID == NoteRoot.workspaceID,
           let row = markdownDocs.first(where: { $0.relPath == ref.relPath }) {
            try? store?.touchMarkdownDoc(id: row.id)   // 只是「最近修改」的排序依据；正文已经落盘
        }
        // 同一篇可能同时开在标签页和笔记小窗里：告诉其余编辑器换成这一版
        emit(.noteSavedInApp(key: ref.key, text: text))
    }

    func noteWasOpened(_ ref: NoteRef) {
        guard ref.sourceID == NoteRoot.workspaceID,
              let row = markdownDocs.first(where: { $0.relPath == ref.relPath }) else { return }
        let now = Date()
        try? store?.updateMarkdownLastOpened(id: row.id, at: now)
        // 内存里那条也跟着改：从前只写库，要等下次重扫才更新，⌘P「最近打开」里刚开过的笔记排不到前面（2026-12-14）
        noteTrees.first { $0.source.id == NoteRoot.workspaceID }?.root.setLastOpened(relPath: ref.relPath, at: now)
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
