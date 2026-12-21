import Foundation

/// 「把现有笔记目录搬进工作区」用到的**路径与文件小工具**（`MARKDOWN-NOTES-PLAN.md §4`）。
///
/// 只依赖 Foundation，`Packages/UniReaderKit/Tests/UniCoreTests/MarkdownLinkTests.swift` 直接编它；真正的复制与落库在
/// `WorkspaceManager+Markdown`。
///
/// 🔴 2026-09-20 用户定「不要改 `[[]]`」之后，这里原来那套**导入计划**（给每篇分配 id、建解析索引、
/// 再逐份重写链接）整段删除了——导入现在就是**把整个目录原样复制进来**，一个字节不改，
/// 链接按名字解析（`NoteIndex`）。
public enum MarkdownImport {

    // MARK: - 路径

    /// 撞名就在扩展名前加 `-2`、`-3`…（`md_doc.rel_path` 是 UNIQUE，必须先避让）。
    public static func availablePath(_ want: String, used: inout Set<String>) -> String {
        if used.insert(want.lowercased()).inserted { return want }
        let ext = want.pathExtension.map { "." + $0 } ?? ""
        let stem = ext.isEmpty ? want : String(want.dropLast(ext.count))
        var n = 2
        while true {
            let candidate = "\(stem)-\(n)\(ext)"
            if used.insert(candidate.lowercased()).inserted { return candidate }
            n += 1
        }
    }
    /// 不扫、不显示的目录名：点开头的、`trash`（不分大小写）。导入、扫描、新建 / 改名笔记目录都按这一条（AL B11，原来 5 份、大小写不一）。
    static func isHiddenName(_ name: String) -> Bool { name.hasPrefix(".") || name.lowercased() == "trash" }

    public static func dropExt(_ s: String) -> String {
        guard let ext = s.pathExtension, !ext.isEmpty else { return s }
        return String(s.dropLast(ext.count + 1))
    }

    // MARK: - 文件系统（执行层用，放这里是为了模块测试测得到；`WorkspaceManager+Markdown` 只是转调）

    /// 递归列文件。跳过隐藏目录与 `.obsidian` / `trash`（方案 §4.1）。
    public static func walk(_ root: URL) -> [URL] {
        let fm = FileManager.default
        guard let it = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var out: [URL] = []
        for case let url as URL in it {
            let name = url.lastPathComponent.lowercased()
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if isDir {
                if isHiddenName(name) { it.skipDescendants() }
                continue
            }
            out.append(url)
        }
        return out
    }

    /// 递归列出**全部子目录**（相对 root），跳过的目录同 `walk`。
    ///
    /// 🔴 空目录也要列出来：目录树是给用户往里加笔记用的，只按「有笔记的路径」建树的话，
    /// 空目录在侧栏上根本不出现，用户没地方右键「在这里新建笔记」（2026-09-20 用户提）。
    public static func walkDirs(_ root: URL) -> [String] {
        let fm = FileManager.default
        guard let it = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var out: [String] = []
        for case let url as URL in it {
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            let name = url.lastPathComponent.lowercased()
            if isHiddenName(name) { it.skipDescendants(); continue }
            out.append(relativePath(of: url, under: root))
        }
        return out
    }

    public static func relativePath(of url: URL, under root: URL) -> String {
        let base = root.standardizedFileURL.path
        let p = url.standardizedFileURL.path
        guard p.hasPrefix(base + "/") else { return url.lastPathComponent }
        return String(p.dropFirst(base.count + 1))
    }

    /// UTF-8 优先；不是 UTF-8 的按系统编码猜一次（导入别人的 vault 时偶尔会遇到）。
    public static func readText(_ url: URL) -> String? {
        if let s = try? String(contentsOf: url, encoding: .utf8) { return s }
        var enc: String.Encoding = .utf8
        return try? String(contentsOf: url, usedEncoding: &enc)
    }

    /// 只读开头那段 frontmatter（`---` 到下一个 `---` / `...`）：建链接索引要每篇笔记的 `aliases:`，不必把整篇正文读进来。
    /// 没有 frontmatter → nil；开头 64 KB 里没等到结束行（frontmatter 长得离谱）→ 读整篇。
    public static func readFrontmatter(_ url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        guard let head = try? h.read(upToCount: 64 * 1024), head.starts(with: Array("---".utf8)) else { return nil }
        let text = String(decoding: head, as: UTF8.self)
        // 按 isNewline 切：Swift 里 "\r\n" 是一个字符，按 "\n" 切不开 CRLF 的文件
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).makeIterator()
        guard lines.next()?.trimmed == "---" else { return nil }
        var out = "---\n"
        while let line = lines.next() {
            out += line + "\n"
            let t = line.trimmed
            if t == "---" || t == "..." { return out }
        }
        return head.count < 64 * 1024 ? nil : readText(url)   // 读完了也没等到结束行 = 不是 frontmatter
    }

    /// 先写 `.part` 再原子改名（同 `ImageAssets.write`）：中途断电只会留一个 `.part`，
    /// 不会留一份写了一半、看着像好的笔记。换不上去（原文件锁着、没权限）就把 `.part` 删掉再抛错，原文件不动。
    public static func writeAtomically(_ text: String, to url: URL) throws {
        let part = url.appendingPathExtension("part")
        try Data(text.utf8).write(to: part, options: .atomic)
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: part)
            } else {
                try FileManager.default.moveItem(at: part, to: url)
            }
        } catch {
            try? FileManager.default.removeItem(at: part)   // 收拾自己刚写的那份；删不掉也不掩盖真正的原因
            throw error
        }
    }

    /// 复制结果。`replaced`：目标里原来就有、内容不同、旧的已先进废纸篓再覆盖的那些（相对目标目录）；
    /// `unchanged`：目标里原来就有、内容一样、没动的个数（同名目录合并时才会有）；
    /// `skipped`：目标里原来就有、内容不同、因为不许覆盖（`overwrite: false`）留着没动的那些（相对目标目录）。
    public struct CopyResult {
        public var files = 0
        public var notes = 0
        public var unchanged = 0
        public var replaced: [String] = []
        public var skipped: [String] = []
        public var failed: [(String, String)] = []
    }

    /// 递归复制一个笔记目录（md + 附件 + 子目录，原样搬）。跳过的目录同 `walk`。
    /// **逐文件复制**而不是 `copyItem` 整个目录：那样会把 `.obsidian` 这类也带进来。
    /// `extra`：另外要搬进来的文件（源文件, 落在 dst 下的相对路径）——vault 里目录外的图片（`externalImages`）。
    /// 目标已存在同名文件（导入时同名目录合并，2026-11-17 用户定）：内容一样跳过；不一样 → **旧的先进废纸篓再覆盖**（红线 11），
    /// 进废纸篓失败就不覆盖、记进 failed。`overwrite: false`（MCP `import_markdown` 默认，2026-12-21）：内容不同的也不碰，记进 skipped。
    @discardableResult
    public static func copyTree(from src: URL, to dst: URL, extra: [(URL, String)] = [], overwrite: Bool = true,
                         trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws -> CopyResult {
        let fm = FileManager.default
        var r = CopyResult()
        let own = walk(src).map { ($0, relativePath(of: $0, under: src)) }
        let ownRels = Set(own.map { $0.1.lowercased() })
        // 目录里自己的文件优先：目录外的图片落点撞上目录里已有的同一路径，就用目录里那份
        let items = own + extra.filter { !ownRels.contains($0.1.lowercased()) }
        for (url, rel) in items {
            let target = dst.appendingPathComponent(rel)
            do {
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: target.path) {
                    if fm.contentsEqual(atPath: url.path, andPath: target.path) { r.unchanged += 1; continue }
                    guard overwrite else { r.skipped.append(rel); continue }
                    try trash(target)
                    r.replaced.append(rel)
                }
                try fm.copyItem(at: url, to: target)
                r.files += 1
                if isMarkdown(url) { r.notes += 1 }
            } catch {
                r.failed.append((rel, "\(error)"))
            }
        }
        return r
    }

    // MARK: - Obsidian：目录外的图片

    /// 往上找 Obsidian vault 的根（含 `.obsidian/` 的那一级，`dir` 自己也算）。找不到 → nil。
    public static func vaultRoot(containing dir: URL) -> URL? {
        let fm = FileManager.default
        var cur = dir.standardizedFileURL
        while true {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: cur.appendingPathComponent(".obsidian").path, isDirectory: &isDir), isDir.boolValue {
                return cur
            }
            let up = cur.deletingLastPathComponent()
            if up.path == cur.path || cur.path == "/" { return nil }
            cur = up
        }
    }

    /// 选中目录里的笔记引用到、但文件在目录**外面**（vault 里别处，如根目录的 `attachments/`）的图片。
    /// 找法照 Obsidian：`![](相对路径)` 先按笔记所在目录算，再按 vault 根算；都不中就按文件名在整个 vault 里找。
    /// 返回 `extra`（源文件, 落点 = 它在 vault 里的相对路径）和一张图都没找到的那些引用名。
    /// 落点保持 vault 内相对路径、正文不改：显示时 `NoteIndex.file(for:)` 会按文件名全库找到它。
    public static func externalImages(in src: URL, vault: URL?) -> (extra: [(URL, String)], missing: [String]) {
        let fm = FileManager.default
        let srcPath = src.standardizedFileURL.path
        func inside(_ u: URL, _ base: String) -> Bool {
            let p = u.standardizedFileURL.path
            return p == base || p.hasPrefix(base + "/")
        }
        func isFile(_ u: URL) -> Bool {
            var d: ObjCBool = false
            return fm.fileExists(atPath: u.path, isDirectory: &d) && !d.boolValue
        }
        var srcByName: [String: URL] = [:]
        for u in walk(src) where !isMarkdown(u) {
            srcByName[u.lastPathComponent.lowercased()] = srcByName[u.lastPathComponent.lowercased()] ?? u
        }
        var vaultByName: [String: URL]?   // 按需才扫整个 vault
        var seen = Set<String>()
        var extra: [(URL, String)] = []
        var missing: [String] = []
        for note in walk(src) where isMarkdown(note) {
            guard let text = readText(note) else { continue }
            for ref in MarkdownLink.imageReferences(text) {
                let clean = ref.hasPrefix("/") ? String(ref.dropFirst()) : ref
                var candidates = [note.deletingLastPathComponent().appendingPathComponent(clean),
                                  src.appendingPathComponent(clean)]
                if let vault { candidates.append(vault.appendingPathComponent(clean)) }
                var hit = candidates.first(where: isFile)
                let name = (clean as NSString).lastPathComponent.lowercased()
                if hit == nil { hit = srcByName[name] }
                if hit == nil, let vault {
                    if vaultByName == nil {
                        var m: [String: URL] = [:]
                        for u in walk(vault) where !isMarkdown(u) {
                            let k = u.lastPathComponent.lowercased()
                            if m[k] == nil { m[k] = u }
                        }
                        vaultByName = m
                    }
                    hit = vaultByName?[name]
                }
                guard let hit else {
                    if seen.insert("?" + ref).inserted { missing.append(ref) }
                    continue
                }
                guard !inside(hit, srcPath), let vault, inside(hit, vault.standardizedFileURL.path) else { continue }
                let rel = relativePath(of: hit, under: vault)
                // 隐藏目录 / trash 里的不搬（扫描时也看不见）
                guard !rel.split(separator: "/").dropLast().contains(where: { isHiddenName(String($0)) }) else { continue }
                if seen.insert(rel.lowercased()).inserted { extra.append((hit, rel)) }
            }
        }
        return (extra, missing)
    }

    public static func isMarkdown(_ url: URL) -> Bool {
        let e = url.pathExtension.lowercased()
        return e == "md" || e == "markdown"
    }


    /// Agent 新建笔记（MCP `create_markdown`，`MARKDOWN-NOTES-PLAN.md §14`）落在源里的哪个相对路径：标题 = 文件名
    /// （去掉多写的 `.md`，非法字符换成 `-`），`folder` 一级一级查。不行 → 一句英文原因（原样回给 Agent）。
    /// `..`、点开头、`trash` 的目录与点开头的文件扫描时跳过（`NoteScan`）——建在那里就看不见了，直接拒绝。
    public static func newNotePath(title: String, folder: String) -> Result<String, NewNoteRejected> {
        noteFileName(title).flatMap { file in
            noteFolderParts(folder).map { ($0 + [file + ".md"]).joined(separator: "/") }
        }
    }

    /// Agent 改名 / 挪目录（MCP `rename_markdown`，`MARKDOWN-NOTES-PLAN.md §15`）之后的相对路径。
    /// `title` 为 nil = **文件名一个字不动**（只挪目录时不能顺手把 `a#b.md` 洗成 `a-b.md`）；给了就按 `newNotePath` 的口径，
    /// 原来的扩展名照留（`.markdown` 不变成 `.md`）。`folder` 为 nil = 留在原目录；空串 = 源根。
    public static func movedNotePath(from relPath: String, title: String?, folder: String?) -> Result<String, NewNoteRejected> {
        let parts = relPath.split(separator: "/").map(String.init)
        guard let oldFile = parts.last else { return .failure(NewNoteRejected("the note path is empty")) }
        let file: String
        if let title {
            let ext = (oldFile as NSString).pathExtension
            switch noteFileName(title) {
            case .failure(let why): return .failure(why)
            case .success(let name): file = name + "." + (ext.isEmpty ? "md" : ext)
            }
        } else {
            file = oldFile
        }
        let dirs: [String]
        if let folder {
            switch noteFolderParts(folder) {
            case .failure(let why): return .failure(why)
            case .success(let d): dirs = d
            }
        } else {
            dirs = Array(parts.dropLast())
        }
        return .success((dirs + [file]).joined(separator: "/"))
    }

    /// Agent 给笔记目录改名 / 挪位置（MCP `move_markdown_folder`，`MARKDOWN-NOTES-PLAN.md §16`）之后的相对路径。
    /// `name` 为 nil = 目录名不变（一个字不动）；`parent` 为 nil = 留在原上级、空串 = 源根。不许挪进它自己里面。
    public static func movedFolderPath(from folder: String, name: String?, parent: String?) -> Result<String, NewNoteRejected> {
        let old = folder.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        guard let oldName = old.last else { return .failure(NewNoteRejected("folder is empty; the source root itself cannot be moved")) }
        var newName = oldName
        if let name {
            let n = name.trimmed
            guard !n.isEmpty else { return .failure(NewNoteRejected("folder name is empty")) }
            newName = safeFileName(n)
            guard !isHiddenName(newName) else {
                return .failure(NewNoteRejected("folder names cannot start with a dot or be 'trash' (such folders are hidden)"))
            }
        }
        let dirs: [String]
        if let parent {
            switch noteFolderParts(parent) {
            case .failure(let why): return .failure(why)
            case .success(let d): dirs = d
            }
        } else {
            dirs = Array(old.dropLast())
        }
        let new = (dirs + [newName]).joined(separator: "/")
        let oldPath = old.joined(separator: "/")
        guard !(new.lowercased() + "/").hasPrefix(oldPath.lowercased() + "/") || new.lowercased() == oldPath.lowercased() else {
            return .failure(NewNoteRejected("a folder cannot be moved into itself"))
        }
        return .success(new)
    }

    /// 标题 → 文件名（不带扩展名）：去掉多写的 `.md`、非法字符换成 `-`，空的 / 点开头的拒绝。
    private static func noteFileName(_ title: String) -> Result<String, NewNoteRejected> {
        var name = title.trimmed
        if name.lowercased().hasSuffix(".md") { name = String(name.dropLast(3)).trimmed }
        guard !name.isEmpty else { return .failure(NewNoteRejected("title is empty")) }
        let file = safeFileName(name)
        guard !file.hasPrefix(".") else {
            return .failure(NewNoteRejected("a note name cannot start with a dot (such files are not shown)"))
        }
        return .success(file)
    }

    /// 源里的相对目录 → 各级目录名（前后的 `/` 与空段去掉）；`..` / 点开头 / `trash` 拒绝。
    private static func noteFolderParts(_ folder: String) -> Result<[String], NewNoteRejected> {
        let parts = folder.split(separator: "/").map { String($0).trimmed }.filter { !$0.isEmpty }
        for p in parts where isHiddenName(p) {   // `..` 也是点开头
            return .failure(NewNoteRejected("folder '\(folder)' is not allowed: no '..', no names starting with a dot, no 'trash' (such folders are hidden)"))
        }
        return .success(parts)
    }

    public struct NewNoteRejected: Error, Equatable {
        public let reason: String
        init(_ r: String) { reason = r }
    }

    /// 文件名里不能出现的字符换成 `-`（同 Obsidian 导出那套口径）。
    public static func safeFileName(_ s: String) -> String {
        var out = s
        for c in ["/", "\\", ":", "*", "?", "\"", "<", ">", "|", "#", "^", "[", "]"] {
            out = out.replacingOccurrences(of: c, with: "-")
        }
        return out.trimmed.nonEmpty ?? "note"
    }
}
