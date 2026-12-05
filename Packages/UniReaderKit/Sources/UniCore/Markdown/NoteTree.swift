import Foundation
import UniStore

/// 笔记的**来源**与**目录树**（`MARKDOWN-NOTES-PLAN.md §8`，2026-09-20 第三批）。
///
/// 只依赖 Foundation（建树、解析索引都是纯函数），`Packages/UniReaderKit/Tests/UniCoreTests/MarkdownLinkTests.swift` 直接编它。
///
/// ## 两种源
///
/// | | 内建（`kind == .workspace`） | 引用（`kind == .reference`） |
/// |---|---|---|
/// | 文件在哪 | 工作区包里的 `Notes/` | 用户指的**外部绝对路径**，App 不搬动它 |
/// | 进不进库 | 进（`md_doc` 当扫描缓存 + 记「上次打开」） | 笔记不进；源列表存 `meta.note_sources` |
/// | 同步 | 跟着工作区走 | 源列表同步（2026-10-29 起），**每台电脑用本机存在的那条路径**；外部目录的内容由外部工具同步 |
///
/// 两种源在界面上一视同仁：侧栏各占一段，底下按**真实目录层级**展开（多级）。
public enum NoteRootKind: String, Codable {
    case workspace
    case reference
}

/// 一个笔记源。
///
/// 引用源可以记**几条路径**（2026-10-29 用户要求）：同一个笔记目录由外部工具同步到几台电脑上、各在各的位置，
/// 每台电脑把自己那条加进来，用的时候取**第一条在本机存在的**（`localPath`）。源列表跟着工作区同步，
/// 两端都改了按目录合并路径（`MirrorDiff.mergeNoteSources`）。
public struct NoteRoot: Codable, Equatable, Identifiable {
    public var id: String
    public var kind: NoteRootKind
    /// `workspace` 源：相对工作区的路径（恒为 `Notes`）。`reference` 源：`paths` 的第一条
    /// （老版本只认这一个字段，写的时候跟着 `paths` 走）。
    public var path: String
    /// `reference` 源：各台电脑上的绝对路径（至少一条）。`workspace` 源不用。
    public var paths: [String]
    /// 侧栏上这一段叫什么（引用源默认取目录名）。
    public var name: String

    /// 内建源的固定身份（一个工作区只有一个，不用存进 `note_sources`）。
    public static let workspaceID = "ws"
    public static let workspaceDir = "Notes"

    public init(id: String, kind: NoteRootKind, paths: [String], name: String) {
        self.id = id
        self.kind = kind
        self.paths = paths
        self.path = paths.first ?? ""
        self.name = name
    }

    public static func workspaceRoot(name: String) -> NoteRoot {
        NoteRoot(id: workspaceID, kind: .workspace, paths: [workspaceDir], name: name)
    }

    private enum CodingKeys: String, CodingKey { case id, kind, path, paths, name }

    /// 老数据只有 `path`：当作只有这一条。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(NoteRootKind.self, forKey: .kind)
        name = try c.decode(String.self, forKey: .name)
        let single = try c.decodeIfPresent(String.self, forKey: .path) ?? ""
        let list = try c.decodeIfPresent([String].self, forKey: .paths) ?? []
        paths = list.isEmpty ? (single.isEmpty ? [] : [single]) : list
        path = paths.first ?? single
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(paths.first ?? path, forKey: .path)
        try c.encode(paths, forKey: .paths)
        try c.encode(name, forKey: .name)
    }

    /// 引用源在这台电脑上用哪条路径：第一条在本机存在的目录；一条都不在 = nil。
    public func localPath(isDirectory: (String) -> Bool = NoteRoot.directoryExists) -> String? {
        paths.first(where: isDirectory)
    }

    public static func directoryExists(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
    }

    /// 这个源的根目录绝对路径。引用源在这台电脑上一条路径都不在时：服务器上有镜像就用镜像（只读，`mirrorURL`），
    /// 没有就给第一条（侧栏照常列出这一段，笔记显示为找不到）。
    public func rootURL(workspace: URL?) -> URL? {
        switch kind {
        case .workspace: return workspace?.appendingPathComponent(path)
        case .reference:
            if let local = localPath() { return URL(fileURLWithPath: local) }
            return mirrorURL(workspace: workspace) ?? URL(fileURLWithPath: path)
        }
    }

    /// 服务器镜像（`MARKDOWN-NOTES-PLAN.md §11`）：这台电脑上没有这个目录、但同步时从服务器拉下来了一份，
    /// 放在 `<工作区>/NotesMirror/<源 id>/`。**只读**——本机不会往里写，也不会往服务器推。
    /// 本机有这个目录时一律以本机文件为准，不读镜像（返回 nil）。
    public func mirrorURL(workspace: URL?, isDirectory: (String) -> Bool = NoteRoot.directoryExists) -> URL? {
        guard kind == .reference, localPath(isDirectory: isDirectory) == nil, let workspace else { return nil }
        let dir = workspace.appendingPathComponent("NotesMirror/\(id)", isDirectory: true)
        return isDirectory(dir.path) ? dir : nil
    }
}

/// 指向一篇笔记：哪个源 + 源内相对路径。**这就是笔记在 App 内部的身份**
/// （文件里的 `[[…]]` 一个字都不改，所以没有、也不需要写进文件的 id）。
public struct NoteRef: Hashable, Codable {
    public var sourceID: String
    /// 相对源根，如 `数学/微积分/极限.md`。
    public var relPath: String

    /// 拼成一个字符串（给引擎当不透明 id、给 `unireader://…&md=` 用）。
    public var key: String { "\(sourceID):\(relPath)" }

    public init(sourceID: String, relPath: String) {
        self.sourceID = sourceID
        self.relPath = relPath
    }
    /// `key` 的反解（第一个冒号之前是源 id）。
    public init?(key: String) {
        guard let i = key.firstIndex(of: ":") else { return nil }
        sourceID = String(key[key.startIndex..<i])
        relPath = String(key[key.index(after: i)...])
        if sourceID.isEmpty || relPath.isEmpty { return nil }
    }

    /// 笔记标题 = 文件名去扩展名（Obsidian 的惯例）。
    public var title: String { MarkdownImport.dropExt(fileName) }
    /// 文件名（带扩展名）。
    public var fileName: String { relPath.split(separator: "/").last.map(String.init) ?? relPath }
    /// 是不是图片（按扩展名，同 `MarkdownLink.imageExts`）。
    public var isImage: Bool { MarkdownLink.imageExts.contains((relPath as NSString).pathExtension.lowercased()) }
    /// 所在目录（源内相对，顶层为空串）。
    public var folder: String {
        let parts = relPath.split(separator: "/").dropLast()
        return parts.joined(separator: "/")
    }
}

/// 一篇笔记在内存里的样子（来自库里那行，或来自目录扫描）。
public struct NoteItem: Equatable, Identifiable {
    public var ref: NoteRef
    public var title: String
    /// 库里那行的 UUID（只有内建源有；引用源为 nil）。给 `unireader://…&md=<uuid>` 与「上次打开」用。
    public var rowID: String?
    public var lastOpenedAt: Date?

    public var id: String { ref.key }

    public init(ref: NoteRef, title: String? = nil, rowID: String? = nil, lastOpenedAt: Date? = nil) {
        self.ref = ref
        self.title = title ?? ref.title
        self.rowID = rowID
        self.lastOpenedAt = lastOpenedAt
    }
}

/// 一个源底下的目录树（**多级**，2026-09-20 用户要求：「需要支持多级目录了，笔记还是很复杂的」）。
///
/// 从 `NoteItem` 的相对路径推出来，**不看库里的 `group_name`**——目录结构是文件系统的事实，
/// 存一份在库里迟早对不上（第一批那套「一级分组 = 第一段目录名」就是因此被推翻的）。
public final class NoteFolder {
    public let name: String
    /// 相对源根的路径（根目录为空串）。
    public let path: String
    public private(set) var folders: [NoteFolder] = []
    public private(set) var notes: [NoteItem] = []
    /// 这一层的图片文件（侧栏列出来、点了快速查看，用户 2026-11-17 要求）。不算笔记：不进 `notes` / `noteCount`、不参与拖拽排序。
    public private(set) var images: [NoteRef] = []

    public init(name: String, path: String) {
        self.name = name
        self.path = path
    }

    public var isEmpty: Bool { folders.isEmpty && notes.isEmpty && images.isEmpty }
    /// 连子目录一起看有没有笔记（段头用：一篇笔记都没有的源仍然要列出来，好让用户往里加）。
    public var hasAnything: Bool { !isEmpty }
    /// 连子目录一起数。
    public var noteCount: Int { notes.count + folders.reduce(0) { $0 + $1.noteCount } }

    /// 把一批笔记按相对路径建成树。同级里**目录在前、笔记在后，各自按名字排**（访达的观感）。
    ///
    /// `dirs` = 源里**全部**子目录（相对源根）。传它进来是为了让**空目录也出现**——
    /// 只按笔记路径建树的话，还没放笔记的目录在侧栏上看不见，用户没地方往里加笔记。
    public static func build(_ items: [NoteItem], images: [NoteRef] = [], dirs: [String] = [], rootName: String) -> NoteFolder {
        let root = NoteFolder(name: rootName, path: "")
        var byPath: [String: NoteFolder] = ["": root]

        func folder(_ path: String) -> NoteFolder {
            if let hit = byPath[path] { return hit }
            let parts = path.split(separator: "/")
            let name = parts.last.map(String.init) ?? path
            let parentPath = parts.dropLast().joined(separator: "/")
            let parent = folder(parentPath)
            let node = NoteFolder(name: name, path: path)
            parent.folders.append(node)
            byPath[path] = node
            return node
        }

        for d in dirs { _ = folder(d) }          // 先把空目录也建出来
        for item in items { folder(item.ref.folder).notes.append(item) }
        for img in images { folder(img.folder).images.append(img) }
        sort(root)
        return root
    }

    /// 换这一层笔记的先后（侧栏拖拽排出来的手动顺序，`WorkspaceManager+Order`）。`notes` 是 `private(set)`，故经这里改。
    public func reorderNotes(_ f: ([NoteItem]) -> [NoteItem]) { notes = f(notes) }

    /// 把库里那行的 UUID / 上次打开补进这一层的条目（`notes` 是 `private(set)`，故由本类型自己改）。
    public func fillNotes(_ cache: [String: LibMarkdownDoc]) {
        for i in notes.indices {
            guard let row = cache[notes[i].ref.relPath] else { continue }
            notes[i].rowID = row.id
            notes[i].lastOpenedAt = row.lastOpenedAt
        }
    }

    private static func sort(_ node: NoteFolder) {
        node.folders.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        node.notes.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        node.images.sort { $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending }
        for f in node.folders { sort(f) }
    }
}

/// 「名字 → 笔记」的解析索引（`[[…]]` 按**名字**解析，方案 §3 改版）。
///
/// 🔴 2026-09-20 用户定：**文件里的 `[[…]]` 一个字都不许改**，所以不能靠写进文件的 id。
/// 代价是 Obsidian 本来的代价：**笔记改名 / 挪目录，指向它的链接就断**——用户明确接受
/// （「哪怕不兼容也不要改」）。
public struct NoteIndex {
    private var exact: [String: NoteRef] = [:]
    private var folded: [String: NoteRef] = [:]
    private var tieBreaks: [String: String] = [:]
    /// 被多篇笔记共用、只能挑一篇的名字。
    public private(set) var ambiguous: [String] = []
    /// 附件（图片等非 md 文件）：相对路径 / 文件名 → 绝对路径。
    private var files: [String: URL] = [:]
    private var filesByName: [String: URL] = [:]
    /// **别名 → 笔记**（优先级低于真名）。
    ///
    /// 🔴 为什么非要有这张表：引擎的 `makeDisplayState` 把 `[[名字|别名]]` 竖线后面那段当成
    /// **不透明 id**（它自己的格式是 `[[名字|<uuid>]]`），于是 `styleWikiLink` 交给
    /// `resolve(displayName:)` 的是**别名**，竖线前面那个真名它自己留着当显示文本，根本不给我们。
    /// 我们又不能让 `name(forID:)` 返回非 nil 去兜（那会让存盘时把显示名写回文件，
    /// `[[名字|别名]]` 变成 `[[别名|别名]]` —— 那是改文件，红线）。
    /// 所以只能反过来：扫一遍全部正文，把每条 `[[名字|别名]]` 的别名登记到它指的那篇上。
    /// 用户 2026-09-20 的 vault 里 47 条链接有 36 条带竖线，不补这张表就全是灰的。
    /// 2026-11-12 起别名也能指向书页（`[[书名#page=3|第三页]]`，`KNOWLEDGE-LINKS-PLAN.md §2`），所以存的是链接目标。
    private var aliases: [String: LinkTarget] = [:]
    private var aliasesFolded: [String: LinkTarget] = [:]
    /// 书库里的书：书名（归一化、小写、去掉 `.pdf`）→ 文档 id。`[[书名]]` / `[[书名#page=12]]` 按它认。
    private var documents: [String: String] = [:]

    /// macOS 上文件名是 NFD、正文里多半是 NFC——不归一化的话「é」这类名字永远查不中。
    public static func normalize(_ s: String) -> String {
        s.trimmed.precomposedStringWithCanonicalMapping
    }

    public mutating func add(_ key: String, _ ref: NoteRef) {
        let k = Self.normalize(key)
        guard !k.isEmpty else { return }
        if let old = exact[k] {
            if old == ref { return }
            if !ambiguous.contains(k) { ambiguous.append(k) }
            // 重名挑 key 字典序最小的那篇：稳定、可预期
            guard ref.key < (tieBreaks[k] ?? "") else { return }
            exact[k] = ref
            tieBreaks[k] = ref.key
            if folded[k.lowercased()] == old { folded[k.lowercased()] = ref }
            return
        }
        exact[k] = ref
        tieBreaks[k] = ref.key
        if folded[k.lowercased()] == nil { folded[k.lowercased()] = ref }
    }

    /// 一篇笔记的三个解析键：标题、相对路径去扩展名、frontmatter 别名（别名由调用方读出来再加）。
    public mutating func add(note: NoteItem) {
        add(note.title, note.ref)
        add(MarkdownImport.dropExt(note.ref.relPath), note.ref)
    }

    /// 登记一条别名（`[[名字|别名]]` 里竖线后面那段 → 名字指的那篇）。
    /// **不覆盖已有的**：同一个别名在不同笔记里指不同目标时，先来的算（稳定、可预期）。
    public mutating func addAlias(_ alias: String, _ ref: NoteRef) { addAlias(alias, target: .note(ref)) }

    public mutating func addAlias(_ alias: String, target: LinkTarget) {
        let k = Self.normalize(alias)
        guard !k.isEmpty, exact[k] == nil else { return }   // 真名优先，别名不许盖掉它
        if aliases[k] == nil { aliases[k] = target }
        if aliasesFolded[k.lowercased()] == nil { aliasesFolded[k.lowercased()] = target }
    }

    // MARK: 书（`KNOWLEDGE-LINKS-PLAN.md §2`）

    private static func documentKey(_ title: String) -> String {
        var k = normalize(title).lowercased()
        if k.hasSuffix(".pdf") { k = String(k.dropLast(4)).trimmingCharacters(in: .whitespaces) }
        return k
    }

    /// 换一份书单（书库变了就换）。同名的书挑 id 字典序最小的那本（稳定）。
    public mutating func setDocuments(_ list: [(id: String, title: String)]) {
        var out: [String: String] = [:]
        for d in list.sorted(by: { $0.id < $1.id }) {
            let k = Self.documentKey(d.title)
            if !k.isEmpty, out[k] == nil { out[k] = d.id }
        }
        documents = out
    }

    public var hasDocuments: Bool { !documents.isEmpty }
    public var documentTable: [String: String] { documents }
    public mutating func copyDocuments(from other: NoteIndex) { documents = other.documents }

    public func document(named name: String) -> String? { documents[Self.documentKey(name)] }

    /// `[[…]]` 里写的东西 → 链到哪（笔记 / 书 / 书的某页）。规矩：
    ///  · 带 `#page=N`（Obsidian 链 PDF 的写法）→ 先当书找，找不到再当笔记；
    ///  · 不带 → 先当笔记找（同名时笔记优先，老链接不受影响），找不到再当书；
    ///  · 最后查别名表（别名可以指向书页）。
    public func target(for raw: String) -> LinkTarget? {
        let (name, page) = Self.pdfAnchor(raw)
        if let page, let d = document(named: name) { return .document(id: d, page: page - 1) }
        if let r = note(for: raw) { return .note(r) }
        // 书名里本来就带 `#` 的（`C#入门`）：整串也试一次
        let whole = raw.split(separator: "|", maxSplits: 1).first.map(String.init) ?? raw
        if let d = document(named: name) ?? document(named: whole) { return .document(id: d, page: page.map { $0 - 1 }) }
        let k = Self.normalize(raw)
        if let t = aliases[k] ?? aliasesFolded[k.lowercased()] { return t }
        return nil
    }

    /// `书名#page=12` / `书名.pdf#page=12&…` / `书名#page=12|别名` → (书名, 12)。没有 `page=` → (名字, nil)。页码 1 起。
    /// 也认简写 `#p=12`（Agent 有时这么写，2026-11-13 用户实测日程里出现过）。
    public static func pdfAnchor(_ raw: String) -> (name: String, page: Int?) {
        var head = raw
        if let bar = head.range(of: "|") { head = String(head[..<bar.lowerBound]) }
        if head.hasSuffix("\\") { head.removeLast() }
        let name = MarkdownLink.linkTarget(raw)
        guard let r = head.range(of: "#page=", options: .caseInsensitive)
                ?? head.range(of: "#p=", options: .caseInsensitive) else { return (name, nil) }
        let digits = head[r.upperBound...].prefix { $0.isNumber }
        return (String(head[..<r.lowerBound]).trimmingCharacters(in: .whitespaces), Int(digits).flatMap { $0 > 0 ? $0 : nil })
    }

    public mutating func addFile(relPath: String, url: URL) {
        let k = Self.normalize(relPath)
        guard !k.isEmpty else { return }
        if files[k] == nil { files[k] = url }
        let name = Self.normalize(relPath.split(separator: "/").last.map(String.init) ?? relPath)
        if filesByName[name] == nil { filesByName[name] = url }
    }

    /// `[[名字]]` / `[[子目录/名字]]` / `[[名字#锚点\\|别名]]` → 哪篇笔记。
    ///
    /// **先按原样查一次**：名字里本来就带 `#` 或 `|` 的笔记（`C#入门` 这种）不该被收拾掉。
    /// 查不中再用 `MarkdownLink.linkTarget` 去掉别名段 / 锚点 / 转义之后重来一遍——
    /// 引擎交给 `resolve(displayName:)` 的就是没收拾过的原串（见那个函数的注释）。
    public func note(for key: String) -> NoteRef? {
        let raw = Self.normalize(key)
        guard !raw.isEmpty else { return nil }
        if let r = lookup(raw) { return r }
        let t = Self.normalize(MarkdownLink.linkTarget(raw))
        if t != raw, let r = lookup(t) { return r }
        // 最后才试别名表（引擎把 `[[名字|别名]]` 的别名当 id 递过来，见 `aliases` 的注释）；只认指向笔记的
        if case .note(let r)? = aliases[raw] ?? aliasesFolded[raw.lowercased()] { return r }
        if t != raw, case .note(let r)? = aliases[t] ?? aliasesFolded[t.lowercased()] { return r }
        return nil
    }

    private func lookup(_ k: String) -> NoteRef? {
        if let r = exact[k] ?? folded[k.lowercased()] { return r }
        // 带扩展名写法 `[[极限.md]]`
        let noExt = MarkdownImport.dropExt(k)
        if noExt != k, let r = exact[noExt] ?? folded[noExt.lowercased()] { return r }
        // 带路径但只对得上末段：`[[数学/极限]]` 写成了别的目录
        if let last = k.split(separator: "/").last.map(String.init), last != k {
            let l = Self.normalize(MarkdownImport.dropExt(last))
            if let r = exact[l] ?? folded[l.lowercased()] { return r }
        }
        return nil
    }

    /// `![[图.png]]` / `![[attachments/图.png]]` → 文件在哪（Obsidian 的规矩：先按路径，再按文件名全库找）。
    public func file(for key: String) -> URL? {
        let k = Self.normalize(key)
        guard !k.isEmpty else { return nil }
        if let u = files[k] { return u }
        let name = Self.normalize(k.split(separator: "/").last.map(String.init) ?? k)
        return filesByName[name]
    }

    public init() {
    }
}

extension NoteIndex {
    /// 笔记改名 / 挪目录 / 删除之后，这段正文里**因此断掉**的 `[[…]]` 名字（MCP `rename_markdown` / `move_markdown_folder` /
    /// `delete_markdown`，`MARKDOWN-NOTES-PLAN.md §15–16`）。`moved`：旧位置 → 新位置（nil = 删掉了）。
    /// 改之前（`before`）指向某篇被动过的笔记、改之后（`after`）不再指向它的新位置（删掉的：改之后什么也指不到）的那些。
    /// 改名 / 挪目录时先联动改链接（`relinked`），这里认的是改完仍然断的；删除只报告。按名字认的那套照旧：只挪目录时 `[[名字]]` 还按名字连得上，不算断。图片嵌入不算。
    public static func linksBroken(in text: String, before: NoteIndex, after: NoteIndex, moved: [NoteRef: NoteRef?]) -> [String] {
        MarkdownLink.wikiReferences(text).filter { name in
            guard let old = before.note(for: name), let entry = moved[old] else { return false }
            let now = after.note(for: name)
            if let target = entry { return now != target }
            return now == nil
        }
    }

    /// 只动了一篇的写法。
    public static func linksBroken(in text: String, before: NoteIndex, after: NoteIndex, from: NoteRef, to: NoteRef?) -> [String] {
        linksBroken(in: text, before: before, after: after, moved: [from: to])
    }

    /// 改名 / 挪目录之后的**联动改链接**（用户 2026-11-17 推翻原红线 9 的「改名不改正文」）：这段正文里改之前指向某篇被挪动的笔记、
    /// 改之后不再指向它新位置的 `[[…]]`，把**目标名那一段**换成新名字；锚点（`#小节`）、别名（`|别名`，含表格里的 `\|`）、
    /// 嵌入的 `!` 原样留着。只改链接本身，正文别的字一个不动；保护区（代码块 / 行内代码 / frontmatter）里的不碰，图片嵌入不算。
    ///
    /// 新名字的写法：原来写的是名字就写新名字，原来带路径（`[[数学/极限]]`）就写新的源内路径；原来带 `.md` 的照样带。
    /// 新名字和别处一篇同名、按名字指不到它时改用路径写法；还是指不到（不该发生）就不改、算进 `unresolved`。
    /// 删除（`moved` 里没有新位置）不在这里：没有新名字可写，照旧只报告断链。
    /// 返回 nil = 这段正文没有要改的。
    public struct Relinked { public var text: String; public var changes: [(from: String, to: String)]; public var unresolved: [String] }

    public static func relinked(_ text: String, before: NoteIndex, after: NoteIndex, moved: [NoteRef: NoteRef]) -> Relinked? {
        guard text.contains("[[") else { return nil }
        let ns = text as NSString
        let guarded = MarkdownLink.protectedRanges(text)
        var edits: [(NSRange, String)] = []
        var changes: [(from: String, to: String)] = []
        var unresolved: [String] = []
        for m in MarkdownLink.wikiRegex.matches(in: text, range: ns.fullRange)
        where !guarded.contains(where: { NSIntersectionRange($0, m.range).length > 0 }) {
            let raw = ns.substring(with: m.range)
            let inner = ns.substring(with: m.range(at: 1))
            let parts = MarkdownLink.WikiParts(inner)
            if raw.hasPrefix("!"), let ext = parts.target.pathExtension, MarkdownLink.imageExts.contains(ext.lowercased()) { continue }
            guard let old = before.note(for: inner), let new = moved[old], after.note(for: inner) != new else { continue }
            // 拆成 名字段 + 尾巴（`#锚点`、`\|` / `|别名`）。名字里本来就带 `#` 的（`C#入门`）整段当名字
            var head = inner, tail = ""
            if let bar = inner.firstIndex(of: "|") {
                head = String(inner[..<bar]); tail = String(inner[bar...])
                while head.hasSuffix("\\") { head.removeLast(); tail = "\\" + tail }
            }
            let afterTitle = old.title.contains("#") ? head.range(of: old.title)?.upperBound : nil
            if let hash = head[(afterTitle ?? head.startIndex)...].firstIndex(of: "#") {
                tail = String(head[hash...]) + tail
                head = String(head[..<hash])
            }
            let name = head.trimmingCharacters(in: .whitespaces)
            let withExt = name.lowercased().hasSuffix(".md")
            let path = MarkdownImport.dropExt(new.relPath)
            var candidates = [name.contains("/") ? path : new.title]
            if !candidates.contains(path) { candidates.append(path) }
            guard let pick = candidates.map({ withExt ? $0 + ".md" : $0 }).first(where: { after.note(for: $0) == new }) else {
                unresolved.append(parts.target)
                continue
            }
            let rebuilt = (raw.hasPrefix("!") ? "!" : "") + "[[" + pick + tail + "]]"
            guard rebuilt != raw else { continue }
            edits.append((m.range, rebuilt))
            changes.append((raw, rebuilt))
        }
        guard !edits.isEmpty || !unresolved.isEmpty else { return nil }
        let out = NSMutableString(string: text)
        for (r, s) in edits.reversed() { out.replaceCharacters(in: r, with: s) }
        return Relinked(text: out as String, changes: changes, unresolved: unresolved)
    }
}
