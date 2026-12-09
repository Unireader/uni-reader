import Foundation
import UniStore

/// 离线副本提示（侧栏最上面那一行，`MirrorMonitor` 算）：工作区一级的状态，侧栏只显示。
public enum MirrorNotice: Equatable {
    /// 我是副本、源盘接上了；第二个值 = 要同步几处（nil = 还在算）
    case sourceBack(URL, Int?)
    /// 我是源、本机副本里有离线写下、还没同步回来的
    case unsynced(URL, Int)

    public var target: URL {
        switch self {
        case .sourceBack(let u, _), .unsynced(let u, _): return u
        }
    }
}

/// 侧栏的树（清理方案 T5，WC C1-1）：哪几段、每段哪几行、什么顺序，只在这里定。纯数据，测试 `SidebarTreeTests`。
///
/// 侧栏按**段**订阅各自的数据（书库 / 笔记 / 画板 / 网页 / 习题…），哪段变了只重建那一段的值，
/// 再按节点身份（`Node.id`）和屏幕上的那一份比，增删挪改到 `NSOutlineView` 上（`SidebarDiff`）。
public enum SidebarTree {
    public enum Kind {
        case notice(MirrorNotice)
        /// 书库的一段：`group` nil = 没有分组时的整份书库（段名是工作区名），"" = 未分组，其余 = 分组名。
        case section(group: String?, title: String)
        case doc(LibDocument)
        /// Markdown 笔记（v15，`MARKDOWN-NOTES-PLAN.md`）。身份是「源 + 源内相对路径」而不是库里的行。
        case md(NoteItem)
        /// 笔记的子目录（多级，2026-09-20 用户要求）。不可选中，只能展开。
        case noteFolder(source: NoteRoot, folder: NoteFolder)
        /// 笔记目录里的图片（用户 2026-11-17），单击开成标签（2026-12-03）。
        case image(NoteRef)
        /// 一个笔记源的段头（内建 `Notes/` 或引用进来的外部目录）。
        case noteSection(source: NoteRoot, folder: NoteFolder)
        /// 画板笔记（v16，`BOARD-NOTE-PLAN.md`）与它们的段头。
        case board(BoardNote)
        case boardSection
        /// 网页（静态 HTML 课件，`WEB-DOC-PLAN.md`）与它们的段头。
        case web(LibWebDoc)
        case webSection
        /// 习题（v20，`EXERCISE-PLAN.md §4.1`）：一个范围一行，行尾「已做 / 共」（§16；`done` nil = 只显示题数）。
        case exercise(ExerciseScope, title: String, count: Int, done: Int?)
        case exerciseSection
        /// 日程（v26，`SCHEDULE-PLAN.md §4`）：最上面一行。
        case schedule

        /// 这一行点开是什么（段头、目录、提示行这类没有）。
        public var content: TabContent? {
            switch self {
            case .doc(let d): return .pdf(documentID: d.id)
            case .md(let n): return .markdown(n.ref)
            case .image(let r): return .image(r)
            case .board(let b): return .board(b.id)
            case .web(let w): return .web(w.id)
            case .exercise(let scope, _, _, _): return .exercises(scope)
            case .schedule: return .schedule
            default: return nil
            }
        }

        /// 节点身份：同一个父节点底下不重复，前后两次建树认得出「还是那一行」。
        /// 能打开的行就是选中键（`TabContent.rowID`）；段头 / 目录 / 提示行用 `§` 开头的键，不会和选中键撞。
        public var identity: String {
            if let c = content { return c.rowID }
            switch self {
            case .notice: return "§notice"
            case .section(let g, _): return g.map { "§group:" + $0 } ?? "§library"
            case .noteSection(let s, _): return "§notes:" + s.id
            case .noteFolder(let s, let f): return "§folder:\(s.id):\(f.path)"
            case .boardSection: return "§boards"
            case .webSection: return "§webs"
            case .exerciseSection: return "§exercises"
            default: return "§?"   // 能打开的行上面已经返回了
            }
        }

        /// 这一行属于哪一段（段各自订各自的数据）。
        public var segment: Segment {
            switch self {
            case .notice: return .notice
            case .schedule: return .schedule
            case .section, .doc: return .library
            case .noteSection, .noteFolder, .md, .image: return .notes
            case .boardSection, .board: return .boards
            case .webSection, .web: return .web
            case .exerciseSection, .exercise: return .exercises
            }
        }

        /// 行上显示的东西一样不一样（不一样才重画那一行）。只比画出来的：书的阅读进度变了不算。
        /// 书行的「本机有没有文件 / 保持离线」不在这里，由侧栏另订（`WorkspaceEvent.documentMarksChanged`）。
        public func looksSame(as o: Kind) -> Bool {
            switch (self, o) {
            case let (.notice(a), .notice(b)): return a == b
            case let (.section(g1, t1), .section(g2, t2)): return g1 == g2 && t1 == t2
            case let (.doc(a), .doc(b)): return a.id == b.id && a.title == b.title
            case let (.md(a), .md(b)): return a.ref == b.ref && a.title == b.title
            case let (.noteFolder(s1, f1), .noteFolder(s2, f2)): return s1.id == s2.id && f1.path == f2.path && f1.name == f2.name
            case let (.image(a), .image(b)): return a == b
            case let (.noteSection(s1, f1), .noteSection(s2, f2)): return s1 == s2 && f1.noteCount == f2.noteCount
            case let (.board(a), .board(b)): return a.id == b.id && a.displayName == b.displayName
            case let (.web(a), .web(b)): return a.id == b.id && a.title == b.title && a.bytes == b.bytes
            case let (.exercise(s1, t1, c1, d1), .exercise(s2, t2, c2, d2)): return s1 == s2 && t1 == t2 && c1 == c2 && d1 == d2
            case (.boardSection, .boardSection), (.webSection, .webSection), (.exerciseSection, .exerciseSection),
                 (.schedule, .schedule): return true
            default: return false
            }
        }

        /// 段头（`NSOutlineView` 的 group 行）。
        public var isSection: Bool {
            switch self {
            case .section, .noteSection, .boardSection, .exerciseSection, .webSection: return true
            default: return false
            }
        }
    }

    /// 侧栏的段，自上而下的顺序。
    public enum Segment: Int, CaseIterable, Comparable {
        case notice, schedule, library, notes, boards, web, exercises
        public static func < (a: Segment, b: Segment) -> Bool { a.rawValue < b.rawValue }
    }

    public struct Node {
        public var kind: Kind
        public var children: [Node]

        public init(_ kind: Kind, _ children: [Node] = []) {
            self.kind = kind
            self.children = children
        }

        public var id: String { kind.identity }

        /// 要记住展开状态的节点用什么键（`SidebarExpansion`）：笔记子目录 = 源 + 路径；有章节的习题行 = 选中键。其余不记。
        public var expansionKey: String? { SidebarTree.expansionKey(kind, hasChildren: !children.isEmpty) }
    }

    public static func expansionKey(_ kind: Kind, hasChildren: Bool) -> String? {
        switch kind {
        case .noteFolder(let src, let folder): return SidebarExpansion.folderKey(source: src.id, path: folder.path)
        case .exercise(let scope, _, _, _) where hasChildren: return scope.rowID
        default: return nil
        }
    }

    // MARK: - 各段

    /// 最上面的离线副本提示（没有就没有这一行）。
    public static func notice(_ n: MirrorNotice?) -> [Node] {
        n.map { [Node(.notice($0))] } ?? []
    }

    /// 日程一行：只在工作区有库时出现。
    public static func schedule(hasLibrary: Bool) -> [Node] {
        hasLibrary ? [Node(.schedule)] : []
    }

    /// 书库：`docs` 已按侧栏顺序（`WorkspaceManager.documentsInSidebarOrder`）。没有分组 → 一段，段名是工作区名（空 = 「书库」）；
    /// 有分组 → 「未分组」在最前（没有未分组的书就不出现），之后每个分组一段（按名字排，空分组不存在：分组是从书上读出来的）。
    public static func library(_ docs: [LibDocument], workspaceName: String) -> [Node] {
        let groups = Array(Set(docs.map(\.group).filter { !$0.isEmpty })).sorted()
        func rows(_ ds: [LibDocument]) -> [Node] { ds.map { Node(.doc($0)) } }
        guard !groups.isEmpty else {
            return [Node(.section(group: nil, title: workspaceName.isEmpty ? L("Library") : workspaceName), rows(docs))]
        }
        var out: [Node] = []
        let ungrouped = docs.filter { $0.group.isEmpty }
        if !ungrouped.isEmpty { out.append(Node(.section(group: "", title: L("Ungrouped")), rows(ungrouped))) }
        for g in groups { out.append(Node(.section(group: g, title: g), rows(docs.filter { $0.group == g }))) }
        return out
    }

    /// Markdown 笔记：每个源一段（内建 `Notes/` 空着时不出现，引用源恒出现），段里按真实目录层级递归。
    public static func notes(_ sections: [(source: NoteRoot, root: NoteFolder)]) -> [Node] {
        sections.filter { !$0.root.isEmpty || $0.source.kind == .reference }.map { s in
            Node(.noteSection(source: s.source, folder: s.root), noteChildren(s.source, s.root))
        }
    }

    /// 一层目录底下：子目录在前、笔记在后、图片最后（各自的顺序由 `NoteFolder` 排好）。
    static func noteChildren(_ source: NoteRoot, _ folder: NoteFolder) -> [Node] {
        folder.folders.map { Node(.noteFolder(source: source, folder: $0), noteChildren(source, $0)) }
            + folder.notes.map { Node(.md($0)) }
            + folder.images.map { Node(.image($0)) }
    }

    /// 画板：一段，空的时候也出现（新建入口在段头右键上）。顺序由 `WorkspaceManager.refreshBoards` 排好。
    public static func boards(_ boards: [BoardNote]) -> [Node] {
        [Node(.boardSection, boards.map { Node(.board($0)) })]
    }

    /// 网页：一段，空的时候也出现（导入入口在段头右键上）。新导入的在前，同一时刻导入的保持原顺序（不按最近打开）。
    public static func web(_ docs: [LibWebDoc]) -> [Node] {
        let sorted = docs.enumerated().sorted { a, b in
            a.element.createdAt != b.element.createdAt ? a.element.createdAt > b.element.createdAt : a.offset < b.offset
        }.map(\.element)
        return [Node(.webSection, sorted.map { Node(.web($0)) })]
    }

    /// 习题：有题才出现（`groups` 由 `ExerciseGroupNode.build` 建好、已填「已做」）。
    public static func exercises(_ groups: [ExerciseGroupNode]) -> [Node] {
        guard !groups.isEmpty else { return [] }
        func make(_ g: ExerciseGroupNode) -> Node {
            Node(.exercise(g.scope, title: g.title, count: g.count, done: g.done), g.children.map(make))
        }
        return [Node(.exerciseSection, groups.map(make))]
    }

    /// 整棵树（各段按 `Segment` 的顺序接起来）。
    public static func build(notice n: MirrorNotice?, hasLibrary: Bool, docs: [LibDocument], workspaceName: String,
                             notes ns: [(source: NoteRoot, root: NoteFolder)], boards bs: [BoardNote], web ws: [LibWebDoc],
                             exercises ex: [ExerciseGroupNode]) -> [Node] {
        notice(n) + schedule(hasLibrary: hasLibrary) + library(docs, workspaceName: workspaceName)
            + notes(ns) + boards(bs) + web(ws) + exercises(ex)
    }

    // MARK: - 笔记拖进目录

    /// 拖的几行（选中键）挪进某个笔记目录：全是笔记、都在这个源里 → 不在目标目录里的那几篇；混了别的 / 跨源 → 空（走排序）。
    public static func noteMoves(_ rowIDs: [String], intoSource source: String, folder: String) -> [NoteRef] {
        var refs: [NoteRef] = []
        for id in rowIDs {
            guard case .markdown(let r)? = TabContent(rowID: id), r.sourceID == source else { return [] }
            refs.append(r)
        }
        return refs.filter { $0.folder != folder }
    }
}
