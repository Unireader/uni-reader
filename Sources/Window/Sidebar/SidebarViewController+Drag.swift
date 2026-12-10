import AppKit
import Combine
import Quartz
import UniCore
import UniStore

/// 侧栏拖拽：Finder 拖进来的 PDF + 同一组里拖拽排序（`SIDEBAR-DRAG-PLAN.md`；清理方案 T18 / WC C1 从 SidebarViewController 拆出）。
extension SidebarViewController {
    // MARK: 拖拽：Finder 拖进来的 PDF + 同一组里拖拽排序（`SIDEBAR-DRAG-PLAN.md`）

    static let rowDragType = NSPasteboard.PasteboardType("tech.xvanturing.unireader.sidebar-row")

    /// 能拖的行：书库分组里的书、目录里的笔记、画板、习题那一段的顶层各行（全部 / 错题本 / 收藏 / 每本书 / 不关联 PDF 的每个分组）
    /// 与错题本 / 收藏底下的书和分组。段头、子目录、章节（跟着书里的页码走）不能拖。
    /// 不关联 PDF 的分组 2026-12-10 起能拖（用户定；原来拖不起来，拖别的行之后还会跳到最前）。
    private func isDraggable(_ n: SidebarNode) -> Bool {
        switch n.kind {
        case .doc, .md, .board: return true
        case .exercise(let scope, _, _, _):
            return scope.chapterPath == nil || scope.isBookLevel
        default: return false
        }
    }

    /// 这几行能不能拖起来：按下的那一行和要拖的每一行都得能拖，且在同一组里。
    func canDragRows(_ rows: IndexSet, at point: NSPoint) -> Bool {
        let hit = outline.row(at: point)
        guard hit >= 0, let h = outline.item(atRow: hit) as? SidebarNode, isDraggable(h) else { return false }
        let nodes = rows.compactMap { outline.item(atRow: $0) as? SidebarNode }
        guard nodes.count == rows.count, nodes.allSatisfy(isDraggable),
              let p = outline.parent(forItem: h) as? SidebarNode else { return false }
        return nodes.allSatisfy { (outline.parent(forItem: $0) as? SidebarNode) === p }
    }

    func outlineView(_ outlineView: NSOutlineView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint,
                     forItems draggedItems: [Any]) {
        draggingRows = true
    }

    func outlineView(_ outlineView: NSOutlineView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint,
                     operation: NSDragOperation) {
        draggingRows = false
        segmentRefresh.request()   // 拖着时攒下的变化（含刚放下存的新顺序）补上
    }

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let n = item as? SidebarNode, isDraggable(n), let id = n.rowID else { return nil }
        let p = NSPasteboardItem()
        p.setString(id, forType: Self.rowDragType)
        return p
    }

    /// 这次拖的是侧栏自己的行（返回它们的 `rowID`）；从 Finder 拖进来的 PDF → nil。
    private func draggedRowIDs(_ info: NSDraggingInfo) -> [String]? {
        guard (info.draggingSource as? NSOutlineView) === outline else { return nil }
        let ids = (info.draggingPasteboard.pasteboardItems ?? []).compactMap { $0.string(forType: Self.rowDragType) }
        return ids.isEmpty ? nil : ids
    }

    /// 拖的那几行在哪一组：共同的父节点（不在同一组 → nil）、组里前面有几行不能拖（子目录 / 全部·错题本·收藏）、
    /// 能拖的那几样现在的先后（`rowID`）。
    private func reorderGroup(_ ids: [String]) -> (parent: SidebarNode, lead: Int, siblings: [String])? {
        let want = Set(ids)
        var parent: SidebarNode?
        for row in 0..<outline.numberOfRows {
            guard let n = outline.item(atRow: row) as? SidebarNode, let id = n.rowID, want.contains(id) else { continue }
            guard let p = outline.parent(forItem: n) as? SidebarNode, parent == nil || parent === p else { return nil }
            parent = p
        }
        guard let p = parent else { return nil }
        let lead = p.children.firstIndex(where: isDraggable) ?? 0
        return (p, lead, p.children.filter(isDraggable).compactMap(\.rowID))
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?,
                     proposedChildIndex index: Int) -> NSDragOperation {
        guard let ids = draggedRowIDs(info) else {
            // Finder 拖进来的 PDF：落在哪都算整表
            outlineView.setDropItem(nil, dropChildIndex: NSOutlineViewDropOnItemIndex)
            return .copy
        }
        // 笔记拖到某个目录（或源根）上：挪进去
        if let item = item as? SidebarNode, let target = noteDropFolder(item), !noteMoves(ids, into: target).isEmpty {
            outlineView.setDropItem(item, dropChildIndex: NSOutlineViewDropOnItemIndex)
            return .move
        }
        // 排序：只在同一组里换位置，不跨组
        guard let g = reorderGroup(ids) else { return [] }
        var at = index
        if index == NSOutlineViewDropOnItemIndex {
            // 悬在同组的一行上：按指针在这一行的上半 / 下半，换成放到它前面 / 后面
            guard let n = item as? SidebarNode, (outlineView.parent(forItem: n) as? SidebarNode) === g.parent,
                  let i = g.parent.children.firstIndex(where: { $0 === n }) else { return [] }
            let p = outlineView.convert(info.draggingLocation, from: nil)
            at = i + (p.y > outlineView.rect(ofRow: outlineView.row(forItem: n)).midY ? 1 : 0)
        } else {
            guard (item as? SidebarNode) === g.parent else { return [] }
        }
        at = min(max(at, g.lead), g.lead + g.siblings.count)
        outlineView.setDropItem(g.parent, dropChildIndex: at)
        return .move
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        if let ids = draggedRowIDs(info) {
            if let item = item as? SidebarNode, let target = noteDropFolder(item) {
                let moves = noteMoves(ids, into: target)
                if !moves.isEmpty { return moveNotes(moves, into: target) }
            }
            guard let g = reorderGroup(ids), (item as? SidebarNode) === g.parent else { return false }
            let order = SidebarOrder.move(g.siblings, dragged: Set(ids), to: index - g.lead)
            guard order != g.siblings else { return false }
            applyOrder(order, in: g.parent)
            return true
        }
        let urls = (info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                       options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        guard !urls.isEmpty else { return false }
        onDropFiles(urls)
        return true
    }

    /// 悬在这一行上时，它代表的笔记目录（目录行 / 源根行）。
    private func noteDropFolder(_ n: SidebarNode) -> (source: NoteRoot, folder: NoteFolder)? {
        switch n.kind {
        case .noteFolder(let s, let f), .noteSection(let s, let f): return (s, f)
        default: return nil
        }
    }

    /// 拖的是笔记、且要挪进的目录与它们现在的目录不同（同源）→ 要挪的笔记；否则空（走排序）。
    private func noteMoves(_ ids: [String], into target: (source: NoteRoot, folder: NoteFolder)) -> [NoteRef] {
        SidebarTree.noteMoves(ids, intoSource: target.source.id, folder: target.folder.path)
    }

    private func moveNotes(_ refs: [NoteRef], into target: (source: NoteRoot, folder: NoteFolder)) -> Bool {
        var moved: [NoteRef: NoteRef] = [:]
        let before = workspace.wiki.snapshot()
        var failures: [String] = []
        for ref in refs {
            // 存盘 → 挪文件 → 标签 / 小窗跟过去（同 `NoteRelink.renameFromUI`）
            MarkdownDocView.flushEditors(showing: ref, in: workspace)
            do {
                let new = try workspace.moveNote(ref, title: nil, folder: target.folder.path)
                if new != ref {
                    ReaderWindowController.noteMoved(from: ref, to: new, in: workspace)
                    moved[ref] = new
                }
            } catch {
                failures.append(String(format: L("“%@”: %@"), ref.title, error.localizedDescription))
            }
        }
        if !failures.isEmpty { Alerts.report(message: failures.joined(separator: "\n"), in: view.window) }
        guard !moved.isEmpty else { return false }
        Task { @MainActor [workspace, weak self] in
            NoteRelink.reportFailures(await NoteRelink.run(workspace, before: before, moved: moved), in: self?.view.window)
        }
        return true
    }

    /// 一组的新顺序存下来（各存各的地方，见 `WorkspaceManager+Order`）；存完侧栏随工作区的变化整树重建。
    private func applyOrder(_ rowIDs: [String], in parent: SidebarNode) {
        do {
            switch parent.kind {
            case .section:
                // 一个分组是整份书库顺序里的几个位置：按新顺序填回去（同右键「上移 / 下移」）
                try workspace.reorderDocuments(SidebarOrder.fill(docsInOrder.map(\.id), group: rowIDs))
            case .noteSection(let source, let folder), .noteFolder(let source, let folder):
                let rels = rowIDs.compactMap { id -> String? in
                    if case .markdown(let r)? = TabContent(rowID: id) { return r.relPath } else { return nil }
                }
                try workspace.setNoteOrder(source: source.id, folder: folder.path, relPaths: rels)
            case .boardSection:
                try workspace.setBoardOrder(rowIDs.compactMap { id -> UUID? in
                    if case .board(let b)? = TabContent(rowID: id) { return b } else { return nil }
                })
            case .exerciseSection:
                // 顶层各行（全部 / 错题本 / 收藏 / 每本书）的先后
                try workspace.setExerciseOrder(rowIDs.compactMap { ExerciseScope(rowID: $0)?.key })
            case .exercise:
                // 错题本 / 收藏底下的几本书和分组：顶层顺序里它们占着的位置按新顺序填
                let books = rowIDs.compactMap { ExerciseScope(rowID: $0) }.filter(\.isBookLevel).map(\.topLevelKey)
                try workspace.setExerciseOrder(SidebarOrder.fill(workspace.exerciseGroups().map(\.scope.key), group: books))
            default:
                break
            }
        } catch {
            Alerts.report(error, in: view.window)
        }
    }
}
