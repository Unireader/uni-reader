import AppKit
import Combine
import Quartz
import UniCore
import UniStore

/// 侧栏（AppKit 版，2026-09 替代原 SwiftUI 版侧栏）：
///  · 当前工作区的文档列表，`NSOutlineView` 源列表样式；有分组时按分组分段（未分组在前）；
///  · 多选（⌘ / ⇧ 点）；恰选一篇时打开它（已开着就切过去，没开就新建标签）；
///  · 服务器工作区里没下载的书：右键「从服务器下载」，行尾显示进度（`DocRowCell`）；
///  · 右键：在新窗口打开 / 上移下移（同一分组段内、多选整批）/ 移到分组 / 在 Finder 显示 / 移出或拷进工作区 /
///    关联为同一文档 / 删除；分组段头右键：改名 / 删除分组；
///  · 同一组里拖拽换位置，只用系统标准拖放与侧栏列表默认的插入线（`+Drag`，`SIDEBAR-DRAG-PLAN.md`，2026-10-31）；
///    2026-09-03 SwiftUI 侧栏上自绘的三版拖拽排序都被用户否决，别重走；另接受从 Finder 拖 PDF 进来；
///  · 顶部一条离线副本提示（源盘插回 / 副本有东西没合回），只提示不打断。
@MainActor
final class SidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    let tabs: TabsModel
    let workspace: WorkspaceManager
    let registry = WorkspaceRegistry.shared
    var onOpenRecent: (URL) -> Void = { _ in }
    var onDropFiles: ([URL]) -> Void = { _ in }
    var onOpenPDF: () -> Void = {}
    /// 右键「新建画板…」：本窗口弹选模式的表。
    var onNewBoard: () -> Void = {}
    /// 右键「导入网页文件夹…」/「从文件夹重新导入…」（参数 = 要替换的那份网页 id）。
    var onImportWebFolder: (String?) -> Void = { _ in }
    var onOpenInNewWindow: (String) -> Void = { _ in }
    /// 笔记右键「打开为小窗」（`NoteWindowController`）。
    var onOpenNoteWindow: (NoteRef) -> Void = { _ in }

    let outline = SidebarOutlineView()
    private let scroll = NSScrollView()
    var roots: [SidebarNode] = []
    private var syncingSelection = false
    /// 展开记忆（`SidebarExpansion`）：笔记目录 / 有章节的习题行**默认全收起**，记住用户自己展开过的那些
    /// （2026-09-20 用户提：「展开不要默认，可以记忆之前的打开状态」）；PDF 分组默认展开，记「收起了谁」。
    /// 存 UserDefaults 按工作区分键——这是本机界面状态，不进库、不跟着离线镜像走。
    var expansion = SidebarExpansion()
    /// 正在按记忆恢复展开状态：这期间 AppKit 发回来的展开/收起通知不算数，别把记忆覆盖了。
    private var restoringExpansion = false
    /// 正在拖侧栏自己的行（拖拽排序）：这期间工作区变了不动行，拖完补上（`draggingSession(endedAt:)`）。
    var draggingRows = false
    private var bag = Set<AnyCancellable>()

    /// 离线副本提示：工作区一级的 `MirrorMonitor` 算好，这里只显示（清理方案 P0-2）。
    private var notice: MirrorMonitor.Notice?

    init(tabs: TabsModel, workspace: WorkspaceManager) {
        self.tabs = tabs
        self.workspace = workspace
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func loadView() {
        outline.style = .sourceList
        outline.headerView = nil
        outline.allowsMultipleSelection = true
        outline.floatsGroupRows = false
        outline.rowSizeStyle = .default
        outline.backgroundColor = .clear
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        outline.addTableColumn(col)
        outline.outlineTableColumn = col
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.action = #selector(rowClicked)
        let menu = NSMenu()
        menu.delegate = self
        outline.menu = menu
        // 收两种拖放：从 Finder 拖进来的 PDF、侧栏自己的行（同一组里拖拽排序，`SIDEBAR-DRAG-PLAN.md`）。
        // 排序用系统自带的拖放与「让出空位」的反馈，不自己画任何东西（2026-09 自绘三版都被否决）
        outline.registerForDraggedTypes([.fileURL, Self.rowDragType])
        outline.setDraggingSourceOperationMask(.move, forLocal: true)
        outline.setDraggingSourceOperationMask([], forLocal: false)
        // 🔴 用侧栏列表默认的插入线，别用 `.gap`：`.gap` 拖动时把被拖的行藏起来、等数据源用移动动画挪完才放出来，
        // 我们放下后是整树重建，藏起来的行视图被复用到别处 → 那一行成了空白（2026-10-31 用户截图：拖「收藏」后它不见了）
        outline.draggingDestinationFeedbackStyle = .sourceList
        // 只有能拖的行拖得起来；按住不能拖的行（段头 / 目录 / 章节）往下拉 = 照常的拖选，不会把别的选中行带着拖走
        outline.canDrag = { [weak self] rows, point in self?.canDragRows(rows, at: point) ?? false }
        outline.onSpace = { [weak self] in self?.toggleQuickLook() ?? false }
        scroll.documentView = outline
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        view = scroll
        installObservers()
        reloadAll()
    }

    // MARK: 订阅

    private func installObservers() {
        loadExpanded()
        // 按段订阅（清理方案 T5）：哪段的数据变了只更新那一段（`markDirty`）。`@Published` 在赋值之前发，
        // 更新排在下一拍（`segmentRefresh`），那时读到的是新值；同一拍里来的几次并成一次。
        let ws = workspace
        ws.$documents.sink { [weak self] _ in self?.markDirty(.library, .exercises) }.store(in: &bag)   // 习题段里书的名字 / 顺序跟着书库
        ws.$name.sink { [weak self] _ in self?.markDirty(.library) }.store(in: &bag)                     // 没分组时书库那段叫工作区名
        ws.$folder.sink { [weak self] _ in self?.markDirty(.schedule) }.store(in: &bag)                  // 日程行只在有库时出现
        ws.$noteTrees.sink { [weak self] _ in self?.markDirty(.notes) }.store(in: &bag)
        ws.$boards.sink { [weak self] _ in self?.markDirty(.boards) }.store(in: &bag)
        ws.$webDocs.sink { [weak self] _ in self?.markDirty(.web) }.store(in: &bag)
        ws.$exerciseSummary.sink { [weak self] _ in self?.markDirty(.exercises) }.store(in: &bag)
        // 书行的标记（本机有没有文件 / 保持离线 / 服务器工作区）：书单没变，只重画那几行
        ws.$localFileFlags.dropFirst().sink { [weak self] _ in self?.markRowsDirty() }.store(in: &bag)
        // 标签换了内容：选中跟着摆（只看标签显示的是什么，会话的变化与它无关）
        tabs.tab.$content
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncSelectionFromTabs() }
            .store(in: &bag)
        // 习题内容 / 顺序 / 「已做」变了：习题段（答对一道新题只有行尾的数变，差出来就是重画那几行）。
        // 日程变了（打勾 / 加 / Agent 排计划）：只重画「日程」那一行的「做完 / 今天几件」
        workspace.events
            .receive(on: DispatchQueue.main)
            .sink { [weak self] e in
                switch e {
                case .exercisesChanged, .exerciseDoneChanged: self?.markDirty(.exercises)
                case .documentMarksChanged: self?.markRowsDirty()
                case .scheduleChanged: self?.reloadScheduleRow()
                default: break
                }
            }
            .store(in: &bag)
        // 服务器工作区的书在下载：就地改那一行的进度，不重建列表
        ServerSyncCoordinator.shared.$downloads
            .receive(on: DispatchQueue.main)
            .sink { [weak self] all in self?.showDownloads(all) }
            .store(in: &bag)
        workspace.mirrorMonitor.$notice
            .removeDuplicates()
            .sink { [weak self] n in self?.setNotice(n) }
            .store(in: &bag)
        // 菜单命令（工作区改名 / 离线副本 / 回收站 / 备份 / 在侧栏中显示）由本窗口的 `ReaderWindowController` 直接调
        //（菜单走响应者链，`NATIVE-TABS-PLAN.md §10.3`）；设置窗里的「管理备份…」经 `AppDelegate.showWorkspaceBackups`。
        // 插拔盘由工作区一级重算一次（`WorkspaceWindows.observeWorkspace`），这里只订结果（`localFileFlags` / `.documentMarksChanged`）
    }

    // MARK: 展开状态（记忆）

    private var expandedKey: String? {
        workspace.folder.map { "noteFolders:" + $0.standardizedFileURL.path }
    }
    private func loadExpanded() {
        guard let k = expandedKey else { return }
        expansion = SidebarExpansion(expanded: Set(UserDefaults.standard.stringArray(forKey: k) ?? []),
                                     collapsedGroups: Set(UserDefaults.standard.stringArray(forKey: "docGroupsCollapsed:" + k) ?? []))
    }
    func saveExpanded() {
        guard let k = expandedKey else { return }
        UserDefaults.standard.set(Array(expansion.expanded).sorted(), forKey: k)
        UserDefaults.standard.set(Array(expansion.collapsedGroups).sorted(), forKey: "docGroupsCollapsed:" + k)
    }

    /// 侧栏的展开状态与滚动位置（切标签时照上一个标签摆，`ReaderWindowController.adoptChrome`）。
    struct ViewState {
        var expansion: SidebarExpansion
        var scroll: NSPoint
    }

    var viewState: ViewState {
        ViewState(expansion: expansion, scroll: scroll.contentView.bounds.origin)
    }

    /// 一个标签 = 一扇窗口，各扇的侧栏各一份：展开状态照抄（只展开 / 收起不一样的那几个），滚动位置照抄。
    func adopt(_ state: ViewState) {
        if expansion != state.expansion {
            expansion = state.expansion
            restoringExpansion = true
            applyExpansion(roots, collapseOthers: true)
            restoringExpansion = false
        }
        restoreScroll(to: state.scroll)
    }

    /// 按记忆该不该展开：PDF 分组看「收起了谁」，其余段头恒展开；笔记目录 / 有章节的习题行看「展开过谁」。
    private func wantsExpanded(_ n: SidebarNode) -> Bool {
        if case .section(let g?, _) = n.kind { return !expansion.collapsedGroups.contains(g) }
        if n.isSection { return true }
        return n.expansionKey.map(expansion.expanded.contains) ?? false
    }

    /// 按记忆展开（自顶向下：父节点收着时子节点展不开）。`collapseOthers`：记忆里没开的、开着的收起来（照抄别的标签时）。
    private func applyExpansion(_ nodes: [SidebarNode], collapseOthers: Bool = false) {
        for n in nodes where n.isExpandable {
            if wantsExpanded(n) { outline.expandItem(n) } else if collapseOthers { outline.collapseItem(n) }
            applyExpansion(n.children, collapseOthers: collapseOthers)
        }
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
        if !restoringExpansion, let node = notification.userInfo?["NSObject"] as? SidebarNode,
           case .section(let g?, _) = node.kind {
            expansion.collapsedGroups.remove(g)
            saveExpanded()
            return
        }
        guard !restoringExpansion,
              let node = notification.userInfo?["NSObject"] as? SidebarNode,
              let k = node.expansionKey else { return }
        expansion.expanded.insert(k)
        saveExpanded()
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        if !restoringExpansion, let node = notification.userInfo?["NSObject"] as? SidebarNode,
           case .section(let g?, _) = node.kind {
            expansion.collapsedGroups.insert(g)
            saveExpanded()
            return
        }
        guard !restoringExpansion,
              let node = notification.userInfo?["NSObject"] as? SidebarNode,
              let k = node.expansionKey else { return }
        expansion.expanded.remove(k)
        saveExpanded()
    }

    // MARK: 数据

    // MARK: 按段增量更新（清理方案 T5）
    //
    // 原来工作区任何 `@Published` 一变就整棵重建（`reloadData` + 逐个展开 + 恢复滚动位置），一次导入 12 本重建 12 次，
    // 又派生出「刚点了三角推迟 0.45 秒」「停手 0.5 秒核对行位置、错了整棵重建兜底」「已做就地改」几块补丁（WC D12）。
    // 现在各段订各自的数据，变了只重建那一段的值（`SidebarTree`），按节点身份和屏幕上的比（`SidebarDiff`）：
    // 删掉没了的、插进新来的、挪动换了位置的、重画显示变了的（`Kind.looksSame`），留下的行（含选中、展开、滚动位置）原样不动。
    //
    // 一个标签 = 一扇窗口，每扇都有一份侧栏：只有最前面的标签当场更新，其余攒着，切过去、露面之前补（`prepareToShow`；
    // 2026-11-28 用户报「好卡」，采样：一次 875 个样本耗在后台标签的侧栏重建上）。

    /// 数据变了、还没更新到屏幕上的段。
    private var dirty: Set<SidebarTree.Segment> = []
    /// 书行 / 笔记段头的标记变了（本机文件、保持离线、盘插拔），书单没变：重画那几行。
    private var rowsDirty = false
    lazy var segmentRefresh = CoalescedRefresh { [weak self] in self?.applyDirty() }

    /// 这扇窗口是不是它那组里正显示着的标签（`NSWindow.isSelectedTab`）。
    private var isFrontTab: Bool { view.window?.isSelectedTab ?? false }

    private func markDirty(_ segs: SidebarTree.Segment...) {
        dirty.formUnion(segs)
        if isFrontTab { segmentRefresh.request() }
    }

    private func markRowsDirty() {
        rowsDirty = true
        if isFrontTab { segmentRefresh.request() }
    }

    /// 切到这个标签、露面之前：攒下的变化补上；选中摆回本标签显示的那一项（在这扇窗口里点开、却开到了别的标签时留下的）。
    func prepareToShow() {
        applyDirty()
        syncSelectionFromTabs(force: true)   // 不管此刻算不算前台标签，都按本标签摆正
        // 标签切到前台：侧栏定位到它（设置可关）。窗口露面之后再滚（此刻滚动视图的大小可能还没定）
        if Self.autoReveal { DispatchQueue.main.async { [weak self] in self?.reveal(focus: false) } }
    }

    /// 侧栏上书的顺序（`WorkspaceManager.documentsInSidebarOrder`）：拖动排序 / 右键上移下移也按这份算，
    /// 否则显示的和算的不是同一个顺序，拖完会乱。
    var docsInOrder: [LibDocument] { workspace.documentsInSidebarOrder }

    /// 一段的值（哪几行、什么顺序只在 `SidebarTree`；习题的行与顺序在 `ExerciseGroupNode.build`，平板抽屉的 `exGroups` 也用它）。
    func build(_ seg: SidebarTree.Segment) -> [SidebarTree.Node] {
        switch seg {
        case .notice: return SidebarTree.notice(notice)
        case .schedule: return SidebarTree.schedule(hasLibrary: workspace.store != nil)
        case .library: return SidebarTree.library(docsInOrder, workspaceName: workspace.name)
        case .notes: return SidebarTree.notes(workspace.noteTrees.map { ($0.source, $0.root) })
        case .boards: return SidebarTree.boards(workspace.boards)
        case .web: return SidebarTree.web(workspace.webDocs)
        case .exercises: return SidebarTree.exercises(workspace.exerciseGroups().map { $0.withDone(workspace.exerciseDone) })   // 行尾「已做 / 共」（§16）
        }
    }

    /// 整棵建一次：只在侧栏刚建好时（之后一律按段更新）。
    private func reloadAll() {
        Probe.hit(.sidebarReload)
        dirty = []
        rowsDirty = false
        roots = SidebarTree.Segment.allCases.flatMap(build).map(SidebarNode.init)
        syncingSelection = true
        outline.reloadData()
        restoringExpansion = true
        applyExpansion(roots)   // 段头默认展开、PDF 分组按记忆收起（2026-11-21 用户要的）；子目录按上次的状态，默认收起
        restoringExpansion = false
        select(ids: Set([tabs.tab.rowID].compactMap { $0 }))
        syncingSelection = false
    }

    /// 把攒下的段更新到屏幕上。拖着行时不动（行在手上，节点挪了会乱），拖完补（`draggingSession(endedAt:)`）。
    func applyDirty() {
        guard !draggingRows, !dirty.isEmpty || rowsDirty else { return }
        let segs = dirty
        dirty = []
        let keep = selectedRowIDs()
        syncingSelection = true
        var newlyExpandable: [SidebarNode] = []
        outline.beginUpdates()
        if !segs.isEmpty {
            var fresh: [SidebarTree.Segment: [SidebarTree.Node]] = [:]
            for seg in segs {
                fresh[seg] = build(seg)
                Self.countUpdate(seg)
            }
            // 顶层：没变的段照抄屏幕上的节点（不往里比），变了的段换成新值
            let target = SidebarTree.Segment.allCases.flatMap { seg -> [(id: String, value: SidebarTree.Node?)] in
                fresh[seg]?.map { ($0.id, $0) } ?? roots.filter { $0.kind.segment == seg }.map { ($0.id, nil) }
            }
            sync(nil, to: target, newlyExpandable: &newlyExpandable)
        }
        if rowsDirty {
            rowsDirty = false
            reloadMarkedRows()
        }
        outline.endUpdates()
        restoringExpansion = true
        applyExpansion(newlyExpandable)   // 新来的段头 / 目录、刚有了章节的习题行：按记忆展开
        restoringExpansion = false
        // 选中的行被删掉又插回来（书换了分组）、或原来没选中：按更新前选中的 / 本标签显示的摆回去
        let want = keep.isEmpty ? Set([tabs.tab.rowID].compactMap { $0 }) : keep
        if selectedRowIDs() != want { select(ids: want) }
        syncingSelection = false
    }

    /// 把 `parent`（nil = 顶层）底下改成 `target`：按身份删 / 插 / 挪（`SidebarDiff`），留下的就地更新（`patch`）。
    /// `value` 为 nil = 这一个照抄屏幕上的（没变的段），不往里比。每一步先改数据源、再告诉大纲视图。
    private func sync(_ parent: SidebarNode?, to target: [(id: String, value: SidebarTree.Node?)],
                      newlyExpandable: inout [SidebarNode]) {
        var cur = parent?.children ?? roots
        func commit() { if let parent { parent.children = cur } else { roots = cur } }
        var inserted = Set<ObjectIdentifier>()
        for step in SidebarDiff.steps(from: cur.map(\.id), to: target.map(\.id)) {
            switch step {
            case .remove(let i):
                cur.remove(at: i)
                commit()
                outline.removeItems(at: IndexSet(integer: i), inParent: parent, withAnimation: [])
            case .insert(let i):
                guard let v = target[i].value else { continue }   // 照抄的一定已经在了
                let n = SidebarNode(v)
                cur.insert(n, at: i)
                commit()
                outline.insertItems(at: IndexSet(integer: i), inParent: parent, withAnimation: [])
                inserted.insert(ObjectIdentifier(n))
                newlyExpandable.append(n)
            case .move(let from, let to):
                cur.insert(cur.remove(at: from), at: to)
                commit()
                outline.moveItem(at: from, inParent: parent, to: to, inParent: parent)
            }
        }
        for (n, t) in zip(cur, target) where !inserted.contains(ObjectIdentifier(n)) {
            if let v = t.value { patch(n, to: v, newlyExpandable: &newlyExpandable) }
        }
    }

    /// 留下的一行换成新值：显示变了（或有没有子节点变了：三角要出现 / 消失）才重画这一行，子节点接着比。
    private func patch(_ n: SidebarNode, to v: SidebarTree.Node, newlyExpandable: inout [SidebarNode]) {
        let redraw = !n.kind.looksSame(as: v.kind) || n.children.isEmpty != v.children.isEmpty
        let gainedChildren = n.children.isEmpty && !v.children.isEmpty
        n.kind = v.kind   // 显示一样也换上新值（右键菜单读的是它）
        sync(n, to: v.children.map { ($0.id, $0) }, newlyExpandable: &newlyExpandable)
        if redraw {
            outline.reloadItem(n, reloadChildren: false)
            Probe.hit(.sidebarRowsReloaded)
        }
        if gainedChildren { newlyExpandable.append(n) }
    }

    /// 书行与笔记段头重画（标记变了、书单没变）。行是按需建的，看不见的那几行建出来时自己读当前的标记。
    private func reloadMarkedRows() {
        for n in roots {
            switch n.kind {
            case .section: for d in n.children { outline.reloadItem(d, reloadChildren: false) }
            case .noteSection: outline.reloadItem(n, reloadChildren: false)
            default: break
            }
        }
    }

    /// 自测按段数更新了几次（提示条、日程两段不数）。
    private static func countUpdate(_ seg: SidebarTree.Segment) {
        switch seg {
        case .library: Probe.hit(.sidebarLibrary)
        case .notes: Probe.hit(.sidebarNotes)
        case .boards: Probe.hit(.sidebarBoards)
        case .web: Probe.hit(.sidebarWeb)
        case .exercises: Probe.hit(.sidebarExercises)
        case .notice, .schedule: break
        }
    }

    /// 滚到别的标签的位置（内容短了就停在能到的最底下；`constrainBoundsRect` 连带算上内容边距）。
    private func restoreScroll(to origin: NSPoint) {
        let clip = scroll.contentView
        guard clip.bounds.origin != origin else { return }
        let target = clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin
        clip.setBoundsOrigin(target)
        scroll.reflectScrolledClipView(clip)
    }

    /// 选中的 **PDF** id（右键作用对象 / 拖拽排序 / 改分组都只认 PDF）。
    func selectedDocIDs() -> Set<String> {
        Set(outline.selectedRowIndexes.compactMap { (outline.item(atRow: $0) as? SidebarNode)?.docID })
    }
    /// 选中的所有条目（PDF + md 笔记，用 `rowID` 区分）。
    func selectedRowIDs() -> Set<String> {
        Set(outline.selectedRowIndexes.compactMap { (outline.item(atRow: $0) as? SidebarNode)?.rowID })
    }

    private func select(ids: Set<String>) {
        var rows = IndexSet()
        for row in 0..<outline.numberOfRows {
            if let id = (outline.item(atRow: row) as? SidebarNode)?.rowID, ids.contains(id) { rows.insert(row) }
        }
        outline.selectRowIndexes(rows, byExtendingSelection: false)
    }

    /// 同 `syncSelectionFromTabs`，给窗口当场调（新开的标签装好内容后，别等订阅下一拍）。
    func syncSelectionNow() { syncSelectionFromTabs(force: true) }

    /// 打开的文档 → 选中（外部改了打开文档：恢复会话 / 新窗口打开 / 删除回落）。
    ///
    /// 🔴 **不在最前面的标签不跟**（`force` 除外）：在 A 标签的侧栏点开一项、开到了新标签 B，开的过程中平板跟随 / 当前会话
    /// 换到 B 会让 A 的标签也发一次变化，A 的侧栏下一拍就把选中改回 A 自己的内容——而 B 要再过几帧才画出来，
    /// 于是刚点的那行先亮、被改回去、B 出来后（B 的侧栏）又亮（用户 2026-11-28：「点了侧边栏入口高亮，新 tab 还没出来就被刷新回去」）。
    /// 不在最前面时留到切回来、露面之前再摆正（`prepareToShow`）。
    private func syncSelectionFromTabs(force: Bool = false) {
        Probe.hit(.sidebarSync)   // 侧栏按标签摆选中一次（同 `pane.refresh`）
        guard !syncingSelection else { return }
        guard force || isFrontTab else { return }
        let want = Set([tabs.tab.rowID].compactMap { $0 })
        guard selectedRowIDs() != want else { return }
        // 当前标签换了内容（同一个标签里换了一篇、开了别的）：侧栏定位到它（设置可关；关了就只在它看得见时选中）
        if Self.autoReveal, isFrontTab, !want.isEmpty {
            reveal(focus: false)
            return
        }
        syncingSelection = true
        select(ids: want)
        syncingSelection = false
    }

    // MARK: 定位当前标签

    /// 标签切到前台 / 换了内容时自动定位（设置 › 通用 › 侧栏，用户 2026-12-02 要的，默认开）。
    static let autoRevealKey = "sidebarAutoReveal"
    static var autoReveal: Bool { UserDefaults.standard.object(forKey: autoRevealKey) as? Bool ?? true }

    /// 菜单「在侧栏中显示当前标签」（⇧⌘J，可在设置里改）：定位，并把键盘焦点给侧栏。
    func revealActiveRow() { reveal(focus: true) }

    /// 在侧栏里定位当前标签：展开它所在的分组 / 目录（顺带更新记忆）、选中、滚到可见。
    /// `focus`：手动执行时把键盘焦点给侧栏；自动定位不抢焦点。
    private func reveal(focus: Bool) {
        guard let want = tabs.tab.rowID else { return }
        func path(to nodes: [SidebarNode], _ trail: [SidebarNode]) -> [SidebarNode]? {
            for n in nodes {
                if n.rowID == want { return trail + [n] }
                if let p = path(to: n.children, trail + [n]) { return p }
            }
            return nil
        }
        guard let chain = path(to: roots, []), let node = chain.last else { return }
        for anc in chain.dropLast() { outline.expandItem(anc) }
        let row = outline.row(forItem: node)
        guard row >= 0 else { return }
        syncingSelection = true
        outline.selectRowIndexes([row], byExtendingSelection: false)
        syncingSelection = false
        outline.scrollRowToVisible(row)
        if focus { view.window?.makeFirstResponder(outline) }
    }

    /// 下载进度变了：可见的书那几行就地更新（行是按需建的，屏幕外的那几行建出来时自己读当前进度）。
    private func showDownloads(_ all: [String: [String: Double]]) {
        guard let folder = workspace.folder else { return }
        let mine = all[WorkspaceRegistry.key(folder)] ?? [:]
        for row in 0..<outline.numberOfRows {
            guard let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: false) as? DocRowCell else { continue }
            cell.setDownload(mine[cell.docID])
        }
    }

    // MARK: NSOutlineViewDataSource

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? SidebarNode)?.children.count ?? roots.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        (item as? SidebarNode)?.children[index] ?? roots[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        // 🔴 段头**与笔记子目录**都要能展开。只写 `isSection` 的话，笔记的多级目录
        // 永远展不开（`expandItem` 变成空操作），侧栏上就只看得到几个文件夹、看不到笔记。
        (item as? SidebarNode)?.isExpandable == true
    }

    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
        (item as? SidebarNode)?.isSection == true
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        (item as? SidebarNode)?.rowID != nil
    }

    /// 段头不要那个展开小三角（它们恒展开，同书库那边的老规矩）；**笔记子目录要有**，
    /// 否则用户没法收起层级很深的目录。
    func outlineView(_ outlineView: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool {
        guard let node = item as? SidebarNode else { return false }
        if case .noteFolder = node.kind { return true }
        if case .section(let g?, _) = node.kind { return !g.isEmpty || workspace.groups.count > 0 }   // PDF 分组可收起
        if case .exercise = node.kind { return !node.children.isEmpty }   // 有章节的书 / 有小节的章
        return false
    }

    /// 「日程」那一行就地重画（行尾的数）。
    private func reloadScheduleRow() {
        guard let node = roots.first(where: { if case .schedule = $0.kind { return true } else { return false } }) else { return }
        outline.reloadItem(node)
    }

    // MARK: 选中 / 点击

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !syncingSelection else { return }
        // 鼠标按下时选中变了：等松手（单击 → `rowClicked`）再打开——拖起来排序的那一下不该顺手把它打开。
        // 松手那一下也不在这里开：能拖的列表是松手时才确认选中，这里和 `rowClicked` 会各开一遍
        // （2026-11-28 采样 + 打点：每次单击都打开两次，第二次在别的标签开过之后又切过去一回）。键盘上下移动照旧当场打开。
        guard Self.selectionChangeOpens(during: NSApp.currentEvent?.type) else { return }
        openSelected()
    }

    /// 选中变了要不要当场打开：鼠标按下 / 松开那一下不开（单击等松手走 `rowClicked`，拖起来排序的那一下不开），别的（键盘上下）当场开。
    static func selectionChangeOpens(during event: NSEvent.EventType?) -> Bool {
        event != .leftMouseDown && event != .leftMouseUp
    }

    /// 选中的恰好一行、又不是当前标签开着的 → 打开它（同侧栏单击）。
    private func openSelected(independent: Bool = false) {
        // 图片：开成标签（2026-12-03 用户定，同笔记）；快速查看面板开着时跟着换图（空格仍可开关面板）
        if !selectedImageURLs().isEmpty { refreshQuickLook() }
        // 多选期间不动当前打开的文档；恰选一篇才联动
        let ids = selectedRowIDs()
        guard ids.count == 1, let id = ids.first else { return }
        guard id != tabs.tab.rowID else {
            if independent { tabs.tab.shareKey = nil }   // ⌘ 单击正开着的那个共用标签：转成独立的，不再被换掉
            return
        }
        guard let content = TabContent(rowID: id) else { return }
        syncingSelection = true
        switch content {
        case .schedule: tabs.openSchedule()
        case .exercises(let scope): tabs.openExercises(scope, newTab: independent)
        case .markdown(let ref): tabs.openMarkdownShared(ref, independent: independent)
        case .image(let ref): tabs.openImageShared(ref, independent: independent)
        case .board(let bid): tabs.openBoard(bid)
        case .web(let wid): tabs.openWebDoc(wid)
        case .pdf(let did): _ = tabs.openDocShared(did, independent: independent)
        }
        syncingSelection = false
        // 开到了组里别的标签（= 别的窗口）时，本窗口的选中留着不动：当场还原会让刚点的那行高亮一闪就没（用户报），
        // 等切回本标签、露面之前再按本标签摆正（`prepareToShow`）
    }

    @objc private func rowClicked() {
        guard let n = outline.item(atRow: outline.clickedRow) as? SidebarNode, case .notice(let notice) = n.kind else {
            // 单击一行松手才打开（见 `outlineViewSelectionDidChange`）；拖起来排序时不会走到这里
            guard outline.clickedRow >= 0, !syncingSelection else { return }
            // ⌘ 单击 = 开成独立标签（系统在 ⌘ 单击时会把这行加进多选，这里改成只选它）
            let independent = NSApp.currentEvent?.modifierFlags.contains(.command) == true
            if independent { outline.selectRowIndexes(IndexSet(integer: outline.clickedRow), byExtendingSelection: false) }
            openSelected(independent: independent)
            return
        }
        switch notice {
        case .sourceBack(let src, let count):
            guard let count else { return }
            // 没东西可同步就别开面板了，直接切回去（那才是插盘时想做的事）
            if count == 0 { switchBack(to: src) } else { presentSync(.fromMirror, switchTo: src) }
        case .unsynced(let mirror, _):
            presentSync(.fromSource(mirror: mirror), switchTo: nil)
        }
    }

    // MARK: 离线副本提示（`MirrorMonitor` 算，这里只显示）

    private func setNotice(_ n: MirrorMonitor.Notice?) {
        // 没变就不重建（切到别的 App、插拔盘、加删书都会来一遍；2026-11-28 采样：开着几个标签就整棵重建几遍）
        guard n != notice else { return }
        notice = n
        markDirty(.notice)
    }

    /// 切回源盘：先开源盘那扇窗，再关副本这扇（次序不能反）。
    func switchBack(to src: URL) {
        onOpenRecent(src)
        registry.requestActivation(forWorkspace: src)
        if let mirror = workspace.folder { registry.evacuate(mirror) }
    }
}
