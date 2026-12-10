import AppKit
import Combine
import Quartz
import UniCore
import UniStore


#if DEBUG
// MARK: - 自测用的访问口（`Sources/SelfTest/`，只在 Debug 包里有）
extension SidebarViewController {
    /// 按段更新后的样子对不对：①节点树和按工作区现在的数据整棵重建的一样（身份、顺序、显示）；
    /// ②大纲视图逐行显示的就是节点树按展开状态摊开的那一串，每个节点的子节点数也对得上。对 = nil，不对 = 第一处不同。
    func selfTestMismatch() -> String? {
        applyDirty()
        func compare(_ ns: [SidebarNode], _ vs: [SidebarTree.Node], _ path: String) -> String? {
            guard ns.map(\.id) == vs.map(\.id) else { return "\(path) 底下：屏幕上 \(ns.map(\.id)) ≠ 重建 \(vs.map(\.id))" }
            for (n, v) in zip(ns, vs) {
                guard n.kind.looksSame(as: v.kind) else { return "\(n.id) 显示的不是最新的" }
                if let m = compare(n.children, v.children, n.id) { return m }
            }
            return nil
        }
        if let m = compare(roots, SidebarTree.Segment.allCases.flatMap(build), "顶层") { return m }
        var shown: [SidebarNode] = []
        func walk(_ ns: [SidebarNode]) -> String? {
            for n in ns {
                shown.append(n)
                if outline.numberOfChildren(ofItem: n) != n.children.count {
                    return "\(n.id)：大纲视图记着 \(outline.numberOfChildren(ofItem: n)) 个子节点，实际 \(n.children.count) 个"
                }
                if outline.isItemExpanded(n), let m = walk(n.children) { return m }
            }
            return nil
        }
        if let m = walk(roots) { return m }
        guard outline.numberOfRows == shown.count else { return "大纲视图 \(outline.numberOfRows) 行，节点树摊开 \(shown.count) 行" }
        for (row, n) in shown.enumerated() where outline.item(atRow: row) as? SidebarNode !== n {
            return "第 \(row) 行显示的不是 \(n.id)"
        }
        return nil
    }

    /// 右键点在身份满足 `match` 的（第一个）节点上时菜单里的各项标题（子菜单写成「父 › 子」；分隔线不算）。没这个节点 → nil。
    func selfTestMenuTitles(_ match: (String) -> Bool) -> [String]? {
        func find(_ ns: [SidebarNode]) -> SidebarNode? {
            for n in ns { if match(n.id) { return n }; if let f = find(n.children) { return f } }
            return nil
        }
        guard let n = find(roots) else { return nil }
        let menu = NSMenu()
        buildMenu(menu, for: n)
        func titles(_ m: NSMenu, _ prefix: String) -> [String] {
            m.items.filter { !$0.isSeparatorItem }.flatMap { it in
                [prefix + it.title] + (it.submenu.map { titles($0, prefix + it.title + " › ") } ?? [])
            }
        }
        return titles(menu, "")
    }

    /// 此刻选中的行（选中键）。
    var selfTestSelected: Set<String> { selectedRowIDs() }

    /// 某个节点此刻是否展开着（按身份找，第一处）。
    func selfTestExpanded(_ id: String) -> Bool? {
        func find(_ ns: [SidebarNode]) -> SidebarNode? {
            for n in ns { if n.id == id { return n }; if let f = find(n.children) { return f } }
            return nil
        }
        return find(roots).map(outline.isItemExpanded)
    }

    /// 习题段里某一行（`ExerciseScope.rowID`）此刻显示的「已做」；没这一行 → nil。
    func selfTestExerciseDone(rowID: String) -> Int?? {
        func find(_ nodes: [SidebarNode]) -> Int?? {
            for n in nodes {
                if case .exercise(let scope, _, _, let done) = n.kind, scope.rowID == rowID { return .some(done) }
                if let r = find(n.children) { return r }
            }
            return nil
        }
        return find(roots)
    }

    /// 习题段里某一行的格子上，行尾那个数的文字与悬停提示（按真格子建出来读）；没这一行 → nil。
    func selfTestExerciseRowCount(rowID: String) -> (text: String, tip: String?)? {
        func find(_ nodes: [SidebarNode]) -> SidebarNode? {
            for n in nodes {
                if case .exercise(let scope, _, _, _) = n.kind, scope.rowID == rowID { return n }
                if let r = find(n.children) { return r }
            }
            return nil
        }
        guard let n = find(roots), let cell = outlineView(outline, viewFor: nil, item: n) else { return nil }
        let labels = cell.subviews.compactMap { $0 as? NSTextField }
        guard let count = labels.last, labels.count >= 2 else { return nil }
        return (count.stringValue, count.toolTip)
    }

    /// 「日程」那一行屏幕上此刻显示的行尾数（读已经摆在屏幕上的格子，不新建——看它有没有跟着刷新）；没有这一行 → nil。
    var selfTestScheduleRowCount: String? {
        guard let r = (0..<outline.numberOfRows).first(where: { if case .schedule = (outline.item(atRow: $0) as? SidebarNode)?.kind { return true }; return false }),
              let cell = outline.view(atColumn: 0, row: r, makeIfNecessary: false) else { return nil }
        return cell.subviews.compactMap { $0 as? NSTextField }.last?.stringValue
    }

    /// 侧栏滚到哪了（裁剪视图的原点 y）；滚到某处。
    var selfTestScrollY: CGFloat { outline.enclosingScrollView?.contentView.bounds.origin.y ?? 0 }
    func selfTestScroll(toY y: CGFloat) {
        guard let sv = outline.enclosingScrollView else { return }
        let maxY = max(0, (sv.documentView?.frame.height ?? 0) - sv.contentView.bounds.height + sv.contentInsets.bottom)
        let minY = -sv.contentInsets.top
        sv.contentView.scroll(to: NSPoint(x: 0, y: min(max(y, minY), maxY)))
        sv.reflectScrolledClipView(sv.contentView)
    }
}
#endif
