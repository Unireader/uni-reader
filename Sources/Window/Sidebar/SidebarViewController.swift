import AppKit
import Combine
import Quartz
import UniStore

/// 侧栏（AppKit 版，替代 SwiftUI `SidebarView`，行为逐条同原版）：
///  · 当前工作区的文档列表，`NSOutlineView` 源列表样式；有分组时按分组分段（未分组在前）；
///  · 多选（⌘ / ⇧ 点）；恰选一篇时打开它（已开着就切过去，没开就新建标签）；
///  · 服务器工作区里没下载的书：右键「从服务器下载」，行尾显示进度（`DocRowCell`）；
///  · 右键：在新窗口打开 / 上移下移（同一分组段内、多选整批）/ 移到分组 / 在 Finder 显示 / 移出或拷进工作区 /
///    关联为同一文档 / 删除；分组段头右键：改名 / 删除分组；
///  · **行级拖拽一概没有**（2026-09-03 用户否决三版拖拽排序，理由与踩坑记在 SwiftUI 版注释里）；
///    只接受从 Finder 拖 PDF 进来；
///  · 顶部一条离线副本提示（源盘插回 / 副本有东西没合回），只提示不打断。
@MainActor
final class SidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    let tabs: TabsModel
    let workspace: WorkspaceManager
    private let registry = WorkspaceRegistry.shared
    var onChooseWorkspace: () -> Void = {}
    var onCreateWorkspace: () -> Void = {}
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

    private let outline = SidebarOutlineView()
    private let scroll = NSScrollView()
    private var roots: [SidebarNode] = []
    private var syncingSelection = false
    /// 笔记目录的展开状态（`"<源 id>:<目录相对路径>"`）。**默认全收起**，记住用户自己展开过的那些
    /// （2026-09-20 用户提：「展开不要默认，可以记忆之前的打开状态」）。
    /// 存 UserDefaults 按工作区分键——这是本机界面状态，不进库、不跟着离线镜像走。
    private var expandedFolders: Set<String> = []
    /// 收起的 PDF 分组（组名；"" = 未分组）。分组默认展开，所以记「收起了谁」。
    private var collapsedGroups: Set<String> = []
    /// 正在按记忆恢复展开状态：这期间 AppKit 发回来的展开/收起通知不算数，别把记忆覆盖了。
    private var restoringExpansion = false
    /// 自动 / 手动定位当前标签时展开祖先节点（不算用户点三角，见 `noteUserToggle`）。
    private var revealing = false
    /// 用户最近一次点三角展开 / 收起的时刻：系统在做行的滑动动画，这时整棵重建会把行留在半路（推迟重建，见 `queueReload`）。
    private var lastUserToggleAt: Date = .distantPast
    private var auditWork: DispatchWorkItem?
    private var lastHealAt: Date = .distantPast
    /// 正在拖侧栏自己的行（拖拽排序）：这期间工作区变了不重建，拖完补一次。
    private var draggingRows = false
    private var reloadAfterDrag = false
    private var reloadQueued = false
    private var bag = Set<AnyCancellable>()
    private var observers: [NSObjectProtocol] = []

    // 离线副本提示（逻辑同原版 `refreshNotice`：一次只跑一趟，期间来的请求记一笔跑完补；卷变了按纪元号丢结果）
    enum Notice: Equatable { case sourceBack(URL, Int?), unsynced(URL, Int) }
    private var notice: Notice?
    private var noticeBusy = false
    private var noticePending = false
    private var noticeEpoch = 0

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
        reload("初次")
        refreshNotice()
    }

    // MARK: 订阅

    private func installObservers() {
        loadExpanded()
        workspace.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.queueReload() }
            .store(in: &bag)
        registry.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.checkMissingRecent() }
            .store(in: &bag)
        tabs.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.syncSelectionFromTabs() }
            .store(in: &bag)
        // 答对一道新题：只是习题那几行行尾的「已做」变了，就地改（`exerciseDone` 不是 `@Published`，不发 `objectWillChange`）
        NotificationCenter.default.publisher(for: .exerciseDoneDidChange, object: workspace)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshExerciseDoneRows() }
            .store(in: &bag)
        // 日程变了（打勾 / 加 / Agent 排计划）：只重画「日程」那一行的「做完 / 今天几件」，不重建列表
        NotificationCenter.default.publisher(for: .scheduleDidChange, object: workspace)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reloadScheduleRow() }
            .store(in: &bag)
        // 服务器工作区的书在下载：就地改那一行的进度，不重建列表
        ServerSyncCoordinator.shared.$downloads
            .receive(on: DispatchQueue.main)
            .sink { [weak self] all in self?.showDownloads(all) }
            .store(in: &bag)
        workspace.$folder
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshNotice() }
            .store(in: &bag)
        workspace.$documents
            .map(\.count)
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshNotice() }   // 加书 / 删书当场推过去
            .store(in: &bag)
        let nc = NotificationCenter.default
        func on(_ name: Notification.Name, _ f: @escaping (SidebarViewController, Notification) -> Void) {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                MainActor.assumeIsolated { if let self { f(self, n) } }
            })
        }
        // 菜单命令（工作区改名 / 离线副本 / 回收站 / 备份 / 在侧栏中显示）由本窗口的 `ReaderWindowController` 直接调
        //（菜单走响应者链，`NATIVE-TABS-PLAN.md §10.3`）；设置窗里的「管理备份…」经 `AppDelegate.showWorkspaceBackups`
        on(NSApplication.willResignActiveNotification) { c, _ in c.refreshNotice() }   // 切走 = 天然的收尾时机
        on(.volumeDidMount) { c, _ in
            c.refreshNotice()
            c.workspace.refreshLocalFileFlags()   // 盘回来了，灰着的书恢复可打开
        }
        on(.volumeWillUnmount) { c, n in c.volumeWentAway(n.object as? URL, settled: false) }
        on(.volumeDidUnmount) { c, n in
            c.volumeWentAway(n.object as? URL, settled: true)
            c.workspace.refreshLocalFileFlags()
        }
    }

    private var isKeyWindow: Bool { view.window?.isKeyWindow == true }

    deinit { for o in observers { NotificationCenter.default.removeObserver(o) } }

    // MARK: 展开状态（记忆）

    private var expandedKey: String? {
        workspace.folder.map { "noteFolders:" + $0.standardizedFileURL.path }
    }
    private func loadExpanded() {
        guard let k = expandedKey else { return }
        expandedFolders = Set(UserDefaults.standard.stringArray(forKey: k) ?? [])
        collapsedGroups = Set(UserDefaults.standard.stringArray(forKey: "docGroupsCollapsed:" + k) ?? [])
    }
    private func saveExpanded() {
        guard let k = expandedKey else { return }
        UserDefaults.standard.set(Array(expandedFolders).sorted(), forKey: k)
        UserDefaults.standard.set(Array(collapsedGroups).sorted(), forKey: "docGroupsCollapsed:" + k)
    }
    private static func folderKey(_ source: NoteRoot, _ folder: NoteFolder) -> String {
        "\(source.id):\(folder.path)"
    }

    /// 要记住展开状态的节点用什么键：笔记子目录 = 源 + 路径；习题的书 / 章节（v20）= 选中键（与笔记目录同存一张表，
    /// 前缀不同不会撞）。其余节点不记。
    private static func expansionKey(_ node: SidebarNode) -> String? {
        switch node.kind {
        case .noteFolder(let src, let folder): return folderKey(src, folder)
        case .exercise(let scope, _, _, _) where !node.children.isEmpty: return scope.rowID
        default: return nil
        }
    }

    /// 按记忆把该展开的目录展开（递归；父目录没展开时子目录也没法展开，所以自顶向下走）。
    private func restoreExpansion(_ nodes: [SidebarNode]) {
        for node in nodes {
            if let k = Self.expansionKey(node), expandedFolders.contains(k) {
                outline.expandItem(node)
            }
            restoreExpansion(node.children)
        }
    }

    /// 侧栏的展开状态与滚动位置（切标签时照上一个标签摆，`ReaderWindowController.adoptChrome`）。
    struct ViewState {
        var expandedFolders: Set<String>
        var collapsedGroups: Set<String>
        var scroll: NSPoint
    }

    var viewState: ViewState {
        ViewState(expandedFolders: expandedFolders, collapsedGroups: collapsedGroups, scroll: scroll.contentView.bounds.origin)
    }

    /// 一个标签 = 一扇窗口，各扇的侧栏各一份：展开状态不一样才整棵重建，滚动位置照抄。
    func adopt(_ state: ViewState) {
        if expandedFolders != state.expandedFolders || collapsedGroups != state.collapsedGroups {
            expandedFolders = state.expandedFolders
            collapsedGroups = state.collapsedGroups
            reload("照抄别的标签的展开状态")
        }
        restoreScroll(to: state.scroll)
        scheduleAudit("照抄滚动位置后")
    }

    func outlineViewItemWillExpand(_ notification: Notification) { noteUserToggle(notification, "展开") }
    func outlineViewItemWillCollapse(_ notification: Notification) { noteUserToggle(notification, "收起") }

    /// 用户点三角展开 / 收起（重建里按记忆展开、定位时展开祖先都不算）：记下时刻（推迟紧跟着来的重建），动画走完核对一次行的位置。
    private func noteUserToggle(_ notification: Notification, _ what: String) {
        guard !restoringExpansion, !revealing else { return }
        lastUserToggleAt = Date()
        let node = notification.userInfo?["NSObject"] as? SidebarNode
        sbLog("\(what)「\(node.map(Self.debugTitle) ?? "?")」")
        scheduleAudit("\(what)后")
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
        if !restoringExpansion, let node = notification.userInfo?["NSObject"] as? SidebarNode,
           case .section(let g?, _) = node.kind {
            collapsedGroups.remove(g)
            saveExpanded()
            return
        }
        guard !restoringExpansion,
              let node = notification.userInfo?["NSObject"] as? SidebarNode,
              let k = Self.expansionKey(node) else { return }
        expandedFolders.insert(k)
        saveExpanded()
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        if !restoringExpansion, let node = notification.userInfo?["NSObject"] as? SidebarNode,
           case .section(let g?, _) = node.kind {
            collapsedGroups.insert(g)
            saveExpanded()
            return
        }
        guard !restoringExpansion,
              let node = notification.userInfo?["NSObject"] as? SidebarNode,
              let k = Self.expansionKey(node) else { return }
        expandedFolders.remove(k)
        saveExpanded()
    }

    // MARK: 数据

    /// 工作区变了：排到下一拍整棵重建一次。
    ///
    /// 🔴 **别每发一次 `objectWillChange` 就重建一遍**（2026-11-10 采样：Agent 经 MCP 连着导 / 改习题时主线程被侧栏重建占满）：
    /// 工作区每个 `@Published` 属性各发一次，一次习题写入就连改 `exerciseSummary` / `exerciseRevision` / `exerciseDone` 三个，
    /// 原来是整棵重载三遍（`reloadData` + 逐个展开 + 恢复滚动位置）。同一拍里来的几次并成一次。
    private func queueReload() {
        // 不在最前面的标签：只记一笔，切到它时再重建（`flushDeferredReload`）
        guard isFrontTab else { reloadDeferred = true; return }
        guard !reloadQueued else { return }
        reloadQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // 刚点了三角（系统还在做行的滑动动画）：等动画走完再重建（2026-12-02 用户报「时不时」行叠在一起，怀疑是这个）
            let wait = 0.45 - Date().timeIntervalSince(self.lastUserToggleAt)
            if wait > 0 {
                self.sbLog("推迟重建 \(Int(wait * 1000))ms（刚点了展开 / 收起）")
                DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                    self?.reloadQueued = false
                    self?.reload("工作区变了（推迟）")
                }
                return
            }
            self.reloadQueued = false
            self.reload("工作区变了")
        }
    }

    // MARK: 不在最前面的标签只攒着（`NATIVE-TABS-PLAN.md`）
    //
    // 一个标签 = 一扇窗口，每扇都有一份侧栏：工作区一有变化（开个画板记「最近打开」、Agent 改习题…），原来是 N 份侧栏
    // 一起整棵重建，开着几个标签就卡几倍（2026-11-28 用户报「好卡」，采样：一次 875 个样本耗在后台标签的侧栏重建上）。
    // 现在只有最前面的标签当场重建，其余记一笔，切过去、窗口露面之前补一次（`ReaderWindowController.tabWillShow`）。

    /// 有变化没来得及重建（窗口不在最前面时攒下的）。
    private var reloadDeferred = false

    /// 这扇窗口是不是它那组里正显示着的标签（`NSWindow.isSelectedTab`）。
    private var isFrontTab: Bool { view.window?.isSelectedTab ?? false }

    /// 切到这个标签、露面之前：攒下的变化补一次重建；选中摆回本标签显示的那一项（在这扇窗口里点开、却开到了别的标签时留下的）。
    func prepareToShow() {
        if reloadDeferred {
            reloadDeferred = false
            reload("切到这个标签，补攒下的")
        }
        syncSelectionFromTabs(force: true)   // 不管此刻算不算前台标签，都按本标签摆正
        // 标签切到前台：侧栏定位到它（设置可关）。窗口露面之后再滚（此刻滚动视图的大小可能还没定）
        if Self.autoReveal { DispatchQueue.main.async { [weak self] in self?.reveal(focus: false) } }
    }

    /// 侧栏上书的顺序（`WorkspaceManager.documentsInSidebarOrder`）：拖动排序 / 右键上移下移也按这份算，
    /// 否则显示的和算的不是同一个顺序，拖完会乱。
    private var docsInOrder: [LibDocument] { workspace.documentsInSidebarOrder }

    /// 侧栏上网页的顺序：按导入时间、新导入的在前（不按最近打开，同 `docsInOrder` / 画板；网页没有手动排序）。
    private var webDocsInOrder: [LibWebDoc] {
        workspace.webDocs.enumerated().sorted { a, b in
            a.element.createdAt != b.element.createdAt ? a.element.createdAt > b.element.createdAt : a.offset < b.offset
        }.map(\.element)
    }

    private func reload(_ reason: String = "") {
        // 拖拽排序进行中别重建（行在手上，节点换掉了会乱）：记一笔，拖完再建（`draggingSession(endedAt:)`）
        if draggingRows { reloadAfterDrag = true; return }
        Probe.hit("sidebar.reload")   // 侧栏整棵重建一次
        // 整树重建前记下滚动位置：新节点先是全收起的，收起那一下内容变矮、位置被压回顶上；
        // 展开完再放回去（用户 2026-10-31：Agent 改习题时侧栏不要跳回顶上）
        let scrolledTo = scroll.contentView.bounds.origin
        var r: [SidebarNode] = []
        if let notice { r.append(SidebarNode(kind: .notice(notice))) }
        // 日程（v26，`SCHEDULE-PLAN.md §4`）：最上面一行，行尾是今天「做完 / 共几件」
        if workspace.store != nil { r.append(SidebarNode(kind: .schedule)) }
        let docs = docsInOrder
        if workspace.groups.isEmpty {
            let sec = SidebarNode(kind: .section(group: nil, title: workspace.name.isEmpty ? L("Library") : workspace.name))
            sec.children = docs.map { SidebarNode(kind: .doc($0)) }
            r.append(sec)
        } else {
            let ungrouped = docs.filter { $0.group.isEmpty }
            if !ungrouped.isEmpty {
                let sec = SidebarNode(kind: .section(group: "", title: L("Ungrouped")))
                sec.children = ungrouped.map { SidebarNode(kind: .doc($0)) }
                r.append(sec)
            }
            for g in workspace.groups {
                let sec = SidebarNode(kind: .section(group: g, title: g))
                sec.children = docs.filter { $0.group == g }.map { SidebarNode(kind: .doc($0)) }
                r.append(sec)
            }
        }
        // Markdown 笔记（v15）：**每个源一段**（内建 `Notes/` + 引用进来的外部目录），
        // 段里按**真实目录层级**递归展开（2026-09-20 用户要求多级目录）。
        for section in workspace.noteTrees where section.root.hasAnything || section.source.kind == .reference {
            let sec = SidebarNode(kind: .noteSection(source: section.source, folder: section.root))
            sec.children = Self.noteChildren(section.source, section.root)
            r.append(sec)
        }
        // 画板笔记（v16）：一段，新建的在前、打开不挪位置（拖过的按手动顺序，`refreshBoards`）。**空的时候也列出段头**——新建入口就在段头右键上。
        let boardSec = SidebarNode(kind: .boardSection)
        boardSec.children = workspace.boards.map { SidebarNode(kind: .board($0)) }
        r.append(boardSec)
        // 网页（静态 HTML 课件，`WEB-DOC-PLAN.md`）：一段，新导入的在前（2026-11-28 起不再按最近打开）；空的时候也列出段头（导入入口在段头右键上）
        let webSec = SidebarNode(kind: .webSection)
        webSec.children = webDocsInOrder.map { SidebarNode(kind: .web($0)) }
        r.append(webSec)
        // 习题（v20）：**有题才出现**（题是 Agent 导进来的，侧栏上没有新建入口，空段没意义）。
        // 全部 / 错题本 / 收藏三行恒在，后面每篇有题的文档一行，顺序同书库。
        // 错题本、收藏也按书 → 章展开（用户 2026-10-11 要的），数的是错题 / 收藏；错题本点哪一级都在那一个错题标签里换。
        // 哪几行、什么顺序只在 `ExerciseGroupNode.build` 一份（平板抽屉的 `exGroups` 也用它）。
        let groups = workspace.exerciseGroups().map { $0.withDone(workspace.exerciseDone) }   // 行尾「已做 / 共」（§16）
        if !groups.isEmpty {
            let sec = SidebarNode(kind: .exerciseSection)
            func make(_ g: ExerciseGroupNode) -> SidebarNode {
                let n = SidebarNode(kind: .exercise(g.scope, title: g.title, count: g.count, done: g.done))
                n.children = g.children.map(make)
                return n
            }
            sec.children = groups.map(make)
            r.append(sec)
        }
        let keep = selectedRowIDs()
        roots = r
        syncingSelection = true
        outline.reloadData()
        restoringExpansion = true
        // 段头默认展开；PDF 分组按记忆收起（2026-11-21 用户要的），其余段头恒展开
        for n in roots where n.isSection {
            if case .section(let g?, _) = n.kind, collapsedGroups.contains(g) { continue }
            outline.expandItem(n)
        }
        restoreExpansion(roots)                                      // 子目录按上次的状态，默认收起
        restoringExpansion = false
        let reselect = keep.isEmpty ? Set([tabs.tab.rowID].compactMap { $0 }) : keep
        select(ids: reselect)
        syncingSelection = false
        restoreScroll(to: scrolledTo)
        sbLog("重建（\(reason)）\(outline.numberOfRows) 行")
        scheduleAudit("重建后（\(reason)）")
    }

    /// 滚回 `reload()` 之前的位置（内容变短了就停在能到的最底下；`constrainBoundsRect` 连带算上内容边距）。
    private func restoreScroll(to origin: NSPoint) {
        let clip = scroll.contentView
        guard clip.bounds.origin != origin else { return }
        let target = clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin
        clip.setBoundsOrigin(target)
        scroll.reflectScrolledClipView(clip)
    }

    /// 一层目录底下的节点：子目录在前、笔记在后（顺序由 `NoteFolder` 排好）。
    private static func noteChildren(_ source: NoteRoot, _ folder: NoteFolder) -> [SidebarNode] {
        var out: [SidebarNode] = []
        for sub in folder.folders {
            let node = SidebarNode(kind: .noteFolder(source: source, folder: sub))
            node.children = noteChildren(source, sub)
            out.append(node)
        }
        out += folder.notes.map { SidebarNode(kind: .md($0)) }
        out += folder.images.map { SidebarNode(kind: .image($0)) }   // 图片排在笔记后面
        return out
    }

    /// 选中的 **PDF** id（右键作用对象 / 拖拽排序 / 改分组都只认 PDF）。
    private func selectedDocIDs() -> Set<String> {
        Set(outline.selectedRowIndexes.compactMap { (outline.item(atRow: $0) as? SidebarNode)?.docID })
    }
    /// 选中的所有条目（PDF + md 笔记，用 `rowID` 区分）。
    private func selectedRowIDs() -> Set<String> {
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
        Probe.hit("sidebar.sync")   // 侧栏按标签摆选中一次（同 `pane.refresh`）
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
        revealing = true
        for anc in chain.dropLast() { outline.expandItem(anc) }
        revealing = false
        let row = outline.row(forItem: node)
        guard row >= 0 else { return }
        syncingSelection = true
        outline.selectRowIndexes([row], byExtendingSelection: false)
        syncingSelection = false
        outline.scrollRowToVisible(row)
        if focus { view.window?.makeFirstResponder(outline) }
    }

    // MARK: 排查：行错位（2026-12-02 用户报「时不时」行叠在一起、中间空出一大块）
    //
    // 打点写 ws 日志（`[SIDEBAR]`，`touch ~/Library/Logs/UniReader-ws.log` 开）：每次重建、用户点三角都记一笔；
    // 停下 0.5 秒后核对可见的每一行——行视图的位置和 `rect(ofRow:)` 对不上、或行与行叠着，就把现场写进日志，并整棵重建一次兜底。

    private func sbLog(_ s: String) { wsLog("[SIDEBAR] " + s) }

    /// 0.5 秒后核对一次（期间又来的合并成一次；动画一般 0.25 秒内走完）。
    private func scheduleAudit(_ reason: String) {
        auditWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.auditRows(reason) }
        auditWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
    }

    /// 可见的行：位置不对 / 互相叠着的列出来（最多 8 条）；没问题 = 空。
    private func misplacedRows() -> [String] {
        let vis = outline.rows(in: outline.visibleRect)
        guard vis.length > 0 else { return [] }
        var bad: [String] = []
        var frames: [(row: Int, frame: NSRect)] = []
        for row in vis.location..<NSMaxRange(vis) {
            guard let rv = outline.rowView(atRow: row, makeIfNecessary: false), !rv.isHidden else { continue }
            let want = outline.rect(ofRow: row)
            frames.append((row, rv.frame))
            if abs(rv.frame.minY - want.minY) > 1 || abs(rv.frame.height - want.height) > 1, bad.count < 8 {
                bad.append("行\(row)「\(rowTitle(row))」应在 y=\(Int(want.minY)) 实际 y=\(Int(rv.frame.minY)) 高 \(Int(rv.frame.height))")
            }
        }
        let sorted = frames.sorted { $0.frame.minY < $1.frame.minY }
        for (a, b) in zip(sorted, sorted.dropFirst()) where b.frame.minY < a.frame.maxY - 1 && bad.count < 8 {
            bad.append("行\(a.row)「\(rowTitle(a.row))」与行\(b.row)「\(rowTitle(b.row))」叠着")
        }
        return bad
    }

    private func auditRows(_ reason: String) {
        guard view.window != nil, isFrontTab, !draggingRows else { return }
        let bad = misplacedRows()
        guard !bad.isEmpty else { return }
        let ago = Date().timeIntervalSince(lastUserToggleAt)
        sbLog("⚠️ 行错位（\(reason)）共 \(outline.numberOfRows) 行，可见 \(outline.rows(in: outline.visibleRect))，"
              + "表高 \(Int(outline.frame.height))，滚到 y=\(Int(scroll.contentView.bounds.minY))，"
              + "距上次点三角 \(ago > 3600 ? "很久" : String(format: "%.2fs", ago))：" + bad.joined(separator: "；"))
        // 兜底：整棵重建一次（2 秒内只做一次，免得来回），0.3 秒后再核对、记下修好没有
        guard Date().timeIntervalSince(lastHealAt) > 2 else { sbLog("2 秒内刚重建兜底过，这次不再重建"); return }
        lastHealAt = Date()
        reload("兜底：行错位")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            let still = self.misplacedRows()
            self.sbLog(still.isEmpty ? "兜底重建后正常" : "兜底重建后仍错位：" + still.joined(separator: "；"))
        }
    }

    private func rowTitle(_ row: Int) -> String {
        (outline.item(atRow: row) as? SidebarNode).map(Self.debugTitle) ?? "?"
    }

    /// 日志里给一行起个看得懂的名字（不打出整个结构体）。
    static func debugTitle(_ n: SidebarNode) -> String {
        switch n.kind {
        case .notice: return "提示条"
        case .section(_, let t): return "段·" + t
        case .doc(let d): return d.title
        case .md(let m): return m.title
        case .noteFolder(_, let f): return "目录·" + f.name
        case .image(let r): return r.fileName
        case .noteSection(let src, _): return "段·" + src.name
        case .board(let b): return b.displayName
        case .boardSection: return "段·画板"
        case .web(let w): return w.title
        case .webSection: return "段·网页"
        case .exercise(_, let t, _, _): return t
        case .exerciseSection: return "段·习题"
        case .schedule: return "日程"
        }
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

    /// 「每组做过几道」变了（答对 / 不判的作答，`WorkspaceManager.refreshExerciseDone`）：就地改习题段里数变了的那几行。
    /// 行的结构（哪几行、题数、名字）和现在显示的对不上——同一拍里题目本身也变了——就交给整棵重建（它读的是最新的数）。
    /// 2026-12-05 起：原来 `exerciseDone` 是 `@Published`，每答一道新题侧栏整棵重建一遍（`reloadData` + 逐个展开 + 恢复滚动位置）。
    private func refreshExerciseDoneRows() {
        guard isFrontTab else { reloadDeferred = true; return }
        guard !draggingRows,
              let sec = roots.first(where: { if case .exerciseSection = $0.kind { return true } else { return false } }) else {
            queueReload()
            return
        }
        let groups = workspace.exerciseGroups().map { $0.withDone(workspace.exerciseDone) }
        var changed: [SidebarNode] = []
        func walk(_ nodes: [SidebarNode], _ gs: [ExerciseGroupNode]) -> Bool {
            guard nodes.count == gs.count else { return false }
            for (n, g) in zip(nodes, gs) {
                guard case .exercise(let scope, let title, let count, let done) = n.kind,
                      scope == g.scope, title == g.title, count == g.count else { return false }
                if done != g.done {
                    n.kind = .exercise(scope, title: title, count: count, done: g.done)
                    changed.append(n)
                }
                guard walk(n.children, g.children) else { return false }
            }
            return true
        }
        guard walk(sec.children, groups) else { queueReload(); return }
        Probe.hit("sidebar.exerciseRows", changed.count)   // 就地改了几行「已做 / 共」
        for n in changed { outline.reloadItem(n, reloadChildren: false) }
    }

    // MARK: 行视图

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let n = item as? SidebarNode else { return nil }
        switch n.kind {
        case .schedule:
            let today = ScheduleDay.today()
            let items = workspace.scheduleItems(from: today, to: today)
            let cell = countCell(symbol: "calendar", title: L("Schedule"), count: items.count, done: items.filter(\.isDone).count)
            cell.toolTip = L("Calendar and to-dos. The number is what’s done of today’s items.")
            return cell
        case .section(_, let title):
            let cell = NSTableCellView()
            let t = NSTextField(labelWithString: title)
            t.font = .preferredFont(forTextStyle: .subheadline)
            t.textColor = .secondaryLabelColor
            t.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(t)
            cell.textField = t
            NSLayoutConstraint.activate([
                t.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                t.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor),
                t.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        case .doc(let doc):
            // 镜像里没带 PDF 的书：灰一档 + 换个图标，不隐藏（隐藏了用户会以为笔记也没了）。
            // 服务器工作区里没文件 = 还没下载（大 PDF 等用到再下），换成下载图标，右键能下
            // 服务器工作区：已下载的提示「已下载到这台 Mac」；勾了「保持离线」的行尾多一个标记（本设备的偏好，§13.15）
            let local = workspace.hasLocalFileCached(doc.id)
            let server = workspace.isServerWorkspace
            let kept = server && ServerSyncCoordinator.shared.isKeptOffline(workspace, documentId: doc.id)
            let tip: String?
            if local {
                tip = !server ? nil : kept ? L("Downloaded to this Mac. Kept offline.") : L("Downloaded to this Mac.")
            } else {
                tip = !server ? L("Not available offline — reconnect the source drive to read it.")
                    : kept ? L("On the server, not downloaded yet. Kept offline: it downloads automatically.")
                    : L("On the server, not downloaded yet. Right-click to download it.")
            }
            let cell = DocRowCell(docID: doc.id,
                                  symbol: local ? "doc.richtext" : server ? "icloud.and.arrow.down" : "doc.badge.ellipsis",
                                  title: doc.title, dim: !local, kept: kept, tip: tip)
            cell.setDownload(ServerSyncCoordinator.shared.downloadProgress(workspace, documentId: doc.id))
            return cell
        case .md(let note):
            // 文件被手动删了 / 引用的盘没挂上 → 灰一档 + 换图标（同 PDF 那条规矩）
            let here = workspace.noteURL(note.ref).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
            return iconCell(symbol: here ? "text.document" : "doc.badge.ellipsis", title: note.title,
                            subtitle: nil, dim: !here,
                            tip: here ? note.ref.relPath : L("The note file is missing."))
        case .noteFolder(_, let folder):
            return iconCell(symbol: "folder", title: folder.name, subtitle: nil, dim: false, tip: folder.path)
        case .image(let ref):
            return iconCell(symbol: "photo", title: ref.fileName, subtitle: nil, dim: false, tip: ref.relPath)
        case .board(let b):
            return iconCell(symbol: "scribble.variable", title: b.displayName, subtitle: nil, dim: false, tip: nil)
        case .exercise(let scope, let title, let count, let done):
            return countCell(symbol: scope.symbolName, title: title, count: count, done: done)
        case .exerciseSection:
            let cell = NSTableCellView()
            let t = NSTextField(labelWithString: L("Exercises"))
            t.font = .preferredFont(forTextStyle: .subheadline)
            t.textColor = .secondaryLabelColor
            t.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(t)
            cell.textField = t
            NSLayoutConstraint.activate([
                t.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                t.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor),
                t.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        case .web(let w):
            return iconCell(symbol: "globe", title: w.title.isEmpty ? L("Web Page") : w.title, subtitle: nil, dim: false,
                            tip: ByteCountFormatter.string(fromByteCount: w.bytes, countStyle: .file))
        case .webSection:
            let cell = NSTableCellView()
            let t = NSTextField(labelWithString: L("Web Pages"))
            t.font = .preferredFont(forTextStyle: .subheadline)
            t.textColor = .secondaryLabelColor
            t.toolTip = L("Right-click to import a web page folder")
            t.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(t)
            cell.textField = t
            NSLayoutConstraint.activate([
                t.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                t.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor),
                t.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        case .boardSection:
            let cell = NSTableCellView()
            let t = NSTextField(labelWithString: L("Boards"))
            t.font = .preferredFont(forTextStyle: .subheadline)
            t.textColor = .secondaryLabelColor
            t.toolTip = L("Right-click to create a board")
            t.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(t)
            cell.textField = t
            NSLayoutConstraint.activate([
                t.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                t.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor),
                t.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        case .noteSection(let source, let folder):
            // 段头：内建源就叫「笔记」，引用源多一枚链接图标 + 各条路径当提示；
            // 这台电脑上一条路径都不在 → 段名后面注明，右键「添加这台电脑上的位置…」
            let cell = NSTableCellView()
            let here = source.kind == .reference ? source.localPath() : nil
            let mirror = source.mirrorURL(workspace: workspace.folder) != nil
            let title = source.kind != .reference ? source.name
                : mirror ? String(format: L("%@ ↗ (server mirror, read-only)"), source.name)
                : here == nil ? String(format: L("%@ ↗ (not on this Mac)"), source.name) : "\(source.name) \u{2197}"
            let t = NSTextField(labelWithString: title)
            t.font = .preferredFont(forTextStyle: .subheadline)
            t.textColor = .secondaryLabelColor
            t.lineBreakMode = .byTruncatingTail
            t.toolTip = source.kind == .reference
                ? String(format: L("Referenced folder · %d notes"), folder.noteCount) + "\n"
                    + source.paths.map { ($0 == here ? "✓ " : "    ") + ($0 as NSString).abbreviatingWithTildeInPath }
                        .joined(separator: "\n")
                    + (mirror ? "\n" + L("None of these folders is on this Mac. This is a read-only copy kept on the server; add the folder's location here to edit it.")
                       : here == nil ? "\n" + L("None of these folders is on this Mac. Right-click to add its location here.") : "")
                : String(format: L("%d notes in this workspace"), folder.noteCount)
            t.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(t)
            cell.textField = t
            NSLayoutConstraint.activate([
                t.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                t.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor),
                t.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        case .notice(let notice):
            switch notice {
            case .sourceBack(_, let count):
                let sub: String
                switch count {
                case .none: sub = L("Checking what needs syncing…")
                case .some(0): sub = L("Both sides match · switch back")
                case .some(let k): sub = String(format: L("%d items to sync · tap to review"), k)
                }
                return iconCell(symbol: "eject", title: L("Source drive is connected"), subtitle: sub, dim: count == nil, tip: nil)
            case .unsynced(_, let count):
                return iconCell(symbol: "externaldrive.badge.timemachine",
                                title: String(format: L("%d items written offline"), count),
                                subtitle: L("Review and sync them back"), dim: false, tip: nil)
            }
        }
    }

    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        if case .notice = (item as? SidebarNode)?.kind { return 40 }
        return outlineView.rowHeight
    }

    private func iconCell(symbol: String, title: String, subtitle: String?, dim: Bool, tip: String?) -> NSView {
        let cell = NSTableCellView()
        let img = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        img.contentTintColor = dim ? .secondaryLabelColor : nil
        let t = NSTextField(labelWithString: title)
        t.lineBreakMode = .byTruncatingTail
        t.textColor = dim ? .secondaryLabelColor : .labelColor
        cell.imageView = img
        cell.textField = t
        cell.toolTip = tip
        let texts: NSView
        if let subtitle {
            let s = NSTextField(labelWithString: subtitle)
            s.font = .preferredFont(forTextStyle: .caption1)
            s.textColor = .secondaryLabelColor
            s.lineBreakMode = .byTruncatingTail
            let v = NSStackView(views: [t, s])
            v.orientation = .vertical
            v.alignment = .leading
            v.spacing = 1
            texts = v
        } else {
            texts = t
        }
        let stack = NSStackView(views: [img, texts])
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -2),
            stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            img.widthAnchor.constraint(equalToConstant: 16),
        ])
        return cell
    }

    /// 习题那几行：图标 + 名字 + 行尾的题数（同「邮件」侧栏的未读数，颜色用 `labelColor`——侧栏是玻璃底，红线 ④）。
    /// 图标 + 名字 + 行尾的数。给了 `done` → 「已做/共」（习题，§16），否则只有数。
    private func countCell(symbol: String, title: String, count: Int, done: Int? = nil) -> NSView {
        let cell = NSTableCellView()
        let img = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        let t = NSTextField(labelWithString: title)
        t.lineBreakMode = .byTruncatingTail
        t.textColor = .labelColor
        let n = NSTextField(labelWithString: count <= 0 ? "" : done.map { "\($0)/\(count)" } ?? String(count))
        if let done, count > 0 { n.toolTip = String(format: L("Done %d of %d"), done, count) }
        n.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        n.textColor = .labelColor
        n.setContentCompressionResistancePriority(.required, for: .horizontal)
        n.setContentHuggingPriority(.required, for: .horizontal)
        t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        cell.imageView = img
        cell.textField = t
        for v in [img, t, n] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; cell.addSubview(v) }
        NSLayoutConstraint.activate([
            img.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            img.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            img.widthAnchor.constraint(equalToConstant: 16),
            t.leadingAnchor.constraint(equalTo: img.trailingAnchor, constant: 6),
            t.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            n.leadingAnchor.constraint(greaterThanOrEqualTo: t.trailingAnchor, constant: 6),
            n.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            n.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    // MARK: 选中 / 点击

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !syncingSelection else { return }
        // 鼠标按下时选中变了：等松手（单击 → `rowClicked`）再打开——拖起来排序的那一下不该顺手把它打开。
        // 松手那一下也不在这里开：能拖的列表是松手时才确认选中，这里和 `rowClicked` 会各开一遍
        // （2026-11-28 采样 + 打点：每次单击都打开两次，第二次在别的标签开过之后又切过去一回）。键盘上下移动照旧当场打开。
        if let t = NSApp.currentEvent?.type, t == .leftMouseDown || t == .leftMouseUp { return }
        openSelected()
    }

    /// 选中的恰好一行、又不是当前标签开着的 → 打开它（同侧栏单击）。
    private func openSelected(byClick: Bool = false, independent: Bool = false) {
        // 图片：开成标签（2026-12-03 用户定，同笔记）；快速查看面板开着时跟着换图（空格仍可开关面板）
        if !selectedImageURLs().isEmpty { refreshQuickLook() }
        // 多选期间不动当前打开的文档；恰选一篇才联动
        let ids = selectedRowIDs()
        guard ids.count == 1, let id = ids.first else { return }
        guard id != tabs.tab.rowID else {
            if independent { tabs.tab.shareKey = nil }   // ⌘ 单击正开着的那个共用标签：转成独立的，不再被换掉
            return
        }
        syncingSelection = true
        if id == ScheduleFocus.rowID {
            tabs.openSchedule()
        } else if let scope = ExerciseScope(rowID: id) {
            tabs.openExercises(scope, newTab: independent)
        } else if id.hasPrefix("md:"), let ref = NoteRef(key: String(id.dropFirst(3))) {
            tabs.openMarkdownShared(ref, independent: independent)
        } else if id.hasPrefix("img:"), let ref = NoteRef(key: String(id.dropFirst(4))) {
            tabs.openImageShared(ref, independent: independent)
        } else if id.hasPrefix(BoardNote.rowPrefix) {
            if let bid = UUID(uuidString: String(id.dropFirst(BoardNote.rowPrefix.count))) { tabs.openBoard(bid) }
        } else if id.hasPrefix(LibWebDoc.rowPrefix) {
            tabs.openWebDoc(String(id.dropFirst(LibWebDoc.rowPrefix.count)))
        } else if !id.hasPrefix("md:"), !id.hasPrefix("img:") {
            _ = tabs.openDocShared(id, independent: independent)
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
            openSelected(byClick: true, independent: independent)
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

    // MARK: 拖拽：Finder 拖进来的 PDF + 同一组里拖拽排序（`SIDEBAR-DRAG-PLAN.md`）

    static let rowDragType = NSPasteboard.PasteboardType("com.xvan.UniReader.sidebarRow")

    /// 能拖的行：书库分组里的书、目录里的笔记、画板、习题那一段的顶层各行（全部 / 错题本 / 收藏 / 每本书）
    /// 与错题本 / 收藏底下的书。段头、子目录、章节（跟着书里的页码走）不能拖。
    private func isDraggable(_ n: SidebarNode) -> Bool {
        switch n.kind {
        case .doc, .md, .board: return true
        case .exercise(let scope, _, _, _):
            switch scope {
            case .chapter, .wrongChapter, .starredChapter: return false
            default: return true
            }
        default: return false
        }
    }

    /// 这几行能不能拖起来：按下的那一行和要拖的每一行都得能拖，且在同一组里。
    private func canDragRows(_ rows: IndexSet, at point: NSPoint) -> Bool {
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
        guard reloadAfterDrag else { return }
        reloadAfterDrag = false
        DispatchQueue.main.async { [weak self] in self?.reload("拖完") }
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
        var refs: [NoteRef] = []
        for id in ids {
            guard id.hasPrefix("md:"), let r = NoteRef(key: String(id.dropFirst(3))) else { return [] }
            guard r.sourceID == target.source.id else { return [] }
            refs.append(r)
        }
        return refs.filter { $0.folder != target.folder.path }
    }

    private func moveNotes(_ refs: [NoteRef], into target: (source: NoteRoot, folder: NoteFolder)) -> Bool {
        var moved: [NoteRef: NoteRef] = [:]
        let before = workspace.wiki.snapshot()
        for ref in refs {
            // 存盘 → 挪文件 → 标签 / 小窗跟过去（同 `NoteRelink.renameFromUI`）
            MarkdownDocView.flushEditors(showing: ref, in: workspace)
            do {
                let new = try workspace.moveNote(ref, title: nil, folder: target.folder.path)
                if new != ref {
                    ReaderWindowController.noteMoved(from: ref, to: new, in: workspace)
                    moved[ref] = new
                }
            } catch let e as WorkspaceManager.NoteAgentError {
                workspace.lastError = e.message
            } catch {
                workspace.lastError = "\(error)"
            }
        }
        guard !moved.isEmpty else { return false }
        Task { @MainActor [workspace] in _ = await NoteRelink.run(workspace, before: before, moved: moved) }
        return true
    }

    /// 一组的新顺序存下来（各存各的地方，见 `WorkspaceManager+Order`）；存完侧栏随工作区的变化整树重建。
    private func applyOrder(_ rowIDs: [String], in parent: SidebarNode) {
        switch parent.kind {
        case .section:
            // 一个分组是整份书库顺序里的几个位置：按新顺序填回去（同右键「上移 / 下移」）
            workspace.reorderDocuments(SidebarOrder.fill(docsInOrder.map(\.id), group: rowIDs))
        case .noteSection(let source, let folder), .noteFolder(let source, let folder):
            let rels = rowIDs.compactMap { $0.hasPrefix("md:") ? NoteRef(key: String($0.dropFirst(3)))?.relPath : nil }
            workspace.setNoteOrder(source: source.id, folder: folder.path, relPaths: rels)
        case .boardSection:
            workspace.setBoardOrder(rowIDs.compactMap { UUID(uuidString: String($0.dropFirst(BoardNote.rowPrefix.count))) })
        case .exerciseSection:
            // 顶层各行（全部 / 错题本 / 收藏 / 每本书）的先后
            workspace.setExerciseOrder(rowIDs.compactMap { ExerciseScope(rowID: $0)?.key })
        case .exercise:
            // 错题本 / 收藏底下的几本书：顶层顺序里那几本书占着的位置按新顺序填
            let books = rowIDs.compactMap { ExerciseScope(rowID: $0)?.documentId }.map { ExerciseScope.document($0).key }
            workspace.setExerciseOrder(SidebarOrder.fill(workspace.exerciseGroups().map(\.scope.key), group: books))
        default:
            break
        }
    }

    // MARK: 右键菜单

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let n = outline.item(atRow: outline.clickedRow) as? SidebarNode else { return }
        switch n.kind {
        case .section(let group?, _) where !group.isEmpty:
            menu.addItem(ClosureMenuItem(L("Rename Group…")) { [weak self] in self?.promptGroup(rename: group) })
            menu.addItem(ClosureMenuItem(L("Delete Group")) { [weak self] in self?.workspace.renameGroup(from: group, to: "") })
        case .doc(let doc):
            buildDocMenu(menu, doc: doc)
        case .md(let note):
            buildNoteMenu(menu, note: note)
        case .image(let ref):
            menu.addItem(ClosureMenuItem(L("Open in New Tab")) { [weak self] in self?.tabs.openImageShared(ref, independent: true) })
            menu.addItem(ClosureMenuItem(L("Quick Look")) { [weak self] in
                guard let self else { return }
                let row = self.outline.row(forItem: n)
                if row >= 0, !self.outline.selectedRowIndexes.contains(row) {
                    self.outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                }
                self.showQuickLook()
            })
            menu.addItem(ClosureMenuItem(L("Show in Finder")) { [weak self] in
                guard let url = self?.imageURL(ref) else { return }
                NSWorkspace.shared.activateFileViewerSelecting([url])
            })
        case .noteSection(let source, _):
            buildNoteSectionMenu(menu, source: source)
        case .boardSection:
            menu.addItem(ClosureMenuItem(L("New Board…")) { [weak self] in self?.onNewBoard() })
        case .board(let b):
            buildBoardMenu(menu, board: b)
        case .webSection:
            menu.addItem(ClosureMenuItem(L("Import Web Page Folder…")) { [weak self] in self?.onImportWebFolder(nil) })
        case .web(let w):
            buildWebMenu(menu, web: w)
        case .exercise(let scope, _, _, _):
            do {
                // 习题默认都在公用标签里换（`TabsModel.openExercises`）；想并排留着就单独开
                menu.addItem(item(L("Open in New Tab"), "plus.square.on.square") { [weak self] in
                    self?.tabs.openExercises(scope, newTab: true)
                })
                // 「全部」底下的一本书：移除 / 恢复章节分级（§14）。错题本、收藏底下的那几行只是筛出来的视图，不放
                if case .document(let docId) = scope { buildExerciseBookMenu(menu, documentId: docId, hasChapters: !n.children.isEmpty) }
                // 不关联 PDF 的题的一个分组（§33）：改名。错题本、收藏底下的那几行只是筛出来的视图，不放
                if case .chapter(ExerciseScope.looseId, let path) = scope, path.count == 1 {
                    menu.addItem(.separator())
                    menu.addItem(item(L("Rename Group…"), "pencil") { [weak self] in self?.promptExerciseGroup(rename: path[0]) })
                }
            }
            // 清除这一组的做题记录（§31）：哪一级都有（全部 / 错题本 / 收藏 / 书 / 章），这一组一道都没做过就不放
            let ids = workspace.exercises(in: scope).map(\.id)
            if let t = ExerciseRecordClear.menuTitle(ids: ids, workspace: workspace) {
                if menu.numberOfItems > 0 { menu.addItem(.separator()) }
                menu.addItem(item(t, "arrow.counterclockwise") { [weak self] in
                    guard let self else { return }
                    ExerciseRecordClear.confirm(ids: ids, workspace: self.workspace, on: self.view.window)
                })
            }
        case .noteFolder(let source, let folder):
            let readOnly = workspace.isMirrorSource(source.id)      // 服务器镜像：不能往里加
            menu.autoenablesItems = false
            let new = ClosureMenuItem(L("New Note Here")) { [weak self] in
                guard let self else { return }
                self.expand(source, folder.path)
                guard let ref = self.workspace.createNote(title: L("Untitled Note"),
                                                          in: source.id, folder: folder.path) else { return }
                self.tabs.openMarkdown(ref)
            }
            new.isEnabled = !readOnly
            menu.addItem(new)
            let newFolder = ClosureMenuItem(L("New Folder…")) { [weak self] in
                self?.promptNewNoteFolder(source: source, parent: folder.path)
            }
            newFolder.isEnabled = !readOnly
            menu.addItem(newFolder)
            menu.addItem(ClosureMenuItem(L("Show in Finder")) { [weak self] in
                guard let root = self?.workspace.noteRootURL(source) else { return }
                NSWorkspace.shared.activateFileViewerSelecting([root.appendingPathComponent(folder.path)])
            })
        default:
            break
        }
        addReferenceItems(menu, clicked: n)
    }

    // MARK: 复制名称 / 在 Agent 中引用（`ACP-AGENT-PLAN.md §11`）

    /// 侧栏每一种条目（顶上的同步提示条除外）末尾都有这两项（用户 2026-10-31 要求）。
    /// 点在多选里的那一行 → 对选中的全部；否则只对这一行。
    private func addReferenceItems(_ m: NSMenu, clicked: SidebarNode) {
        if case .notice = clicked.kind { return }
        let selected = outline.selectedRowIndexes.compactMap { outline.item(atRow: $0) as? SidebarNode }
            .filter { if case .notice = $0.kind { return false } else { return true } }
        let nodes = selected.contains(clicked) ? selected : [clicked]
        m.autoenablesItems = false
        if m.numberOfItems > 0 { m.addItem(.separator()) }
        m.addItem(item(L("Copy Name"), "doc.on.doc") { [weak self] in
            guard let self else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(nodes.map(self.displayName).joined(separator: "\n"), forType: .string)
        })
        let agent = item(L("Reference in Agent"), "at") { [weak self] in self?.referenceInAgent(nodes) }
        agent.isEnabled = AgentPanelModel.shared.canAttach(from: tabs.windowID)
        m.addItem(agent)
    }

    /// 侧栏上这一行显示的名字（「复制名称」复制的就是它）。
    private func displayName(_ n: SidebarNode) -> String {
        switch n.kind {
        case .notice: return ""
        case .schedule: return L("Schedule")
        case .section(_, let title): return title
        case .doc(let d): return d.title
        case .md(let note): return note.title
        case .image(let ref): return ref.fileName
        case .noteFolder(_, let folder): return folder.name
        case .noteSection(let source, _): return source.name
        case .board(let b): return b.displayName
        case .boardSection: return L("Boards")
        case .web(let w): return w.title
        case .webSection: return L("Web Pages")
        case .exercise(_, let title, _, _): return title
        case .exerciseSection: return L("Exercises")
        }
    }

    /// 这一行在 Agent 那边是什么（`AgentMention+Workspace`）。
    private func mention(_ n: SidebarNode) -> AgentMention? {
        switch n.kind {
        case .notice, .schedule, .web, .webSection: return nil
        case .section(let group, let title):
            let docs = n.children.compactMap { if case .doc(let d) = $0.kind { d } else { nil } }
            switch group {
            case nil: return .documents(docs, key: "library", title: title, what: "All PDFs", in: workspace)
            case ""?: return .documents(docs, key: "ungrouped", title: title, what: "The PDFs in no group", in: workspace)
            case let g?: return .documents(docs, key: "group:" + g, title: title, what: "The PDFs in the group \"\(g)\"",
                                           in: workspace)
            }
        case .doc(let d): return .pdf(d, in: workspace)
        case .md(let note): return .note(note, in: workspace)
        case .image: return nil
        case .noteFolder(let source, let folder): return .folder(source: source, path: folder.path, in: workspace)
        case .noteSection(let source, _): return .folder(source: source, path: "", in: workspace)
        case .board(let b): return .board(b, in: workspace)
        case .boardSection: return .boards(workspace.boards, title: L("Boards"), in: workspace)
        case .exercise(let scope, _, let count, _): return .exercises(scope, count: count, in: workspace)
        case .exerciseSection: return .exercises(.all, count: workspace.exerciseSummary.total, in: workspace)
        }
    }

    private func referenceInAgent(_ nodes: [SidebarNode]) {
        let ms = nodes.compactMap(mention)
        guard !ms.isEmpty, !AgentPanelModel.shared.reference(ms, from: tabs.windowID) else { return }
        let a = NSAlert()
        a.messageText = String(format: L("%@ is not available."), AgentPanelModel.shared.agentName(for: tabs.windowID))
        if let win = view.window { a.beginSheetModal(for: win) } else { a.runModal() }
    }

    /// 习题里一本书那一行的章节分级（`EXERCISE-PLAN.md §14`）：有章节树 → 「移除章节分级…」（先确认）；
    /// 没有 → 「按目录分章节」（每道题按页码去 PDF 自带目录里找，同列表右键「设置章节…」的「按页码自动」）。
    private func buildExerciseBookMenu(_ m: NSMenu, documentId: String, hasChapters: Bool) {
        m.addItem(.separator())
        if hasChapters {
            m.addItem(item(L("Remove Chapters…"), "list.bullet") { [weak self] in self?.confirmRemoveChapters(documentId) })
        } else {
            m.addItem(item(L("Group by Table of Contents"), "list.bullet.indent") { [weak self] in
                self?.groupExercisesByTOC(documentId)
            })
        }
    }

    /// 习题分组改名（`EXERCISE-PLAN.md §33`）：分组就是这些题章节路径的第一级，改名 = 这一组题都换成新名字；
    /// 新名字已经有了 = 并进那个分组。各窗口里开着这个分组的习题标签跟着换。
    private func promptExerciseGroup(rename old: String) {
        textPrompt(title: L("Rename Group"), placeholder: L("Group Name"), initial: old) { [weak self] raw in
            guard let self else { return }
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name != old else { return }
            self.workspace.renameExerciseGroup(old, to: name)
            for c in self.workspace.readers.all { c.tabs.exerciseGroupRenamed(from: old, to: name) }
        }
    }

    private func confirmRemoveChapters(_ documentId: String) {
        let a = NSAlert()
        a.messageText = String(format: L("Remove the chapters of “%@”?"), workspace.exerciseScopeTitle(.document(documentId)))
        a.informativeText = L("Its questions will no longer be grouped by chapter in the sidebar. The questions, your answers, mistakes, stars and notes stay as they are. Questions imported into this book later won’t be grouped either. To group them again, right-click the book and choose Group by Table of Contents; chapters you set by hand can’t be brought back.")
        a.addButton(withTitle: L("Remove Chapters"))
        a.addButton(withTitle: L("Cancel"))
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard let self, resp == .alertFirstButtonReturn else { return }
            self.workspace.clearExerciseChapters(documentId: documentId)
            // 各窗口里开着这本书某一章的习题标签退回整本书（不然留着一个空章节）
            for c in self.workspace.readers.all { c.tabs.exerciseChaptersRemoved(documentId: documentId) }
        }
        if let win = view.window { a.beginSheetModal(for: win, completionHandler: finish) } else { finish(a.runModal()) }
    }

    private func groupExercisesByTOC(_ documentId: String) {
        let ws = workspace
        ExerciseOriginal.chapters(documentId: documentId, workspace: ws) { [weak self] toc in
            guard toc.isEmpty else {
                ws.autoAssignExerciseChapters(ids: ws.exercises(in: .document(documentId)).map(\.id), toc: toc)
                return
            }
            let a = NSAlert()
            a.messageText = L("This PDF has no table of contents")
            a.informativeText = L("Chapters can only be found from a PDF’s own table of contents. You can still set a chapter by hand: right-click questions in the list and choose Set Chapter…, or ask the agent to fill them in.")
            a.addButton(withTitle: L("OK"))
            if let win = self?.view.window { a.beginSheetModal(for: win) } else { a.runModal() }
        }
    }

    /// 改名一篇笔记：侧栏右键「重命名…」与菜单「文件 › 重命名笔记…」共用（存盘 → 改名 → 标签跟过去 → 联动改 `[[…]]`，
    /// `NoteRelink.renameFromUI`）。服务器镜像只读，不弹。
    func promptRenameNote(_ ref: NoteRef) {
        guard !workspace.isMirrorSource(ref.sourceID) else { NSSound.beep(); return }
        textPrompt(title: L("Rename Note"), placeholder: L("Note name"), initial: ref.title) { [weak self] name in
            guard let self else { return }
            if NoteRelink.renameFromUI(ref, to: name, in: self.workspace) == nil,
               let e = self.workspace.lastError { self.presentNoteError(e) }
        }
    }

    /// md 笔记的右键菜单。没有「分组 / 排序 / 关联为同一文档」那一排——那些是 PDF 书库的事。
    private func buildNoteMenu(_ m: NSMenu, note: NoteItem) {
        let external = workspace.noteSource(id: note.ref.sourceID)?.kind == .reference
        let readOnly = workspace.isMirrorSource(note.ref.sourceID)      // 服务器镜像：不能改名 / 删
        m.autoenablesItems = false
        m.addItem(ClosureMenuItem(L("Open in New Tab")) { [weak self] in self?.tabs.openMarkdownShared(note.ref, independent: true) })
        m.addItem(ClosureMenuItem(L("Open in Small Window")) { [weak self] in self?.onOpenNoteWindow(note.ref) })
        m.addItem(.separator())
        let rename = ClosureMenuItem(L("Rename…")) { [weak self] in self?.promptRenameNote(note.ref) }
        rename.isEnabled = !readOnly
        m.addItem(rename)
        m.addItem(ClosureMenuItem(L("Show in Finder")) { [weak self] in
            guard let url = self?.workspace.noteURL(note.ref) else { return }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        })
        m.addItem(.separator())
        let trash = ClosureMenuItem(L("Move to Trash…")) { [weak self] in
            guard let self else { return }
            let a = NSAlert()
            a.messageText = String(format: L("Move “%@” to the Trash?"), note.title)
            a.informativeText = external
                ? String(format: L("This file lives in a referenced folder outside the workspace:\n%@"),
                         self.workspace.noteURL(note.ref)?.path ?? note.ref.relPath)
                : L("Links pointing at it will show as broken.")
            a.addButton(withTitle: L("Move to Trash"))
            a.addButton(withTitle: L("Cancel"))
            guard a.runModal() == .alertFirstButtonReturn else { return }
            self.workspace.deleteNote(note.ref)
            for t in self.workspace.readers.tabs { t.closeMarkdownIfGone() }
        }
        trash.isEnabled = !readOnly
        m.addItem(trash)
    }

    /// 画板笔记的右键菜单：新建 / 改名 / 删除（进回收站，可从「文件 › 最近删除」恢复）。
    private func buildBoardMenu(_ m: NSMenu, board b: BoardNote) {
        m.addItem(ClosureMenuItem(L("New Board…")) { [weak self] in self?.onNewBoard() })
        m.addItem(.separator())
        m.addItem(ClosureMenuItem(L("Rename…")) { [weak self] in
            self?.textPrompt(title: L("Rename Board"), placeholder: L("Board name"), initial: b.title) { name in
                self?.renameBoard(b.id, to: name)
            }
        })
        m.addItem(.separator())
        m.addItem(ClosureMenuItem(L("Delete…")) { [weak self] in
            guard let self else { return }
            let a = NSAlert()
            a.messageText = String(format: L("Delete “%@”?"), b.displayName)
            a.informativeText = L("They go to Recently Deleted and can be put back from File ▸ Recently Deleted.")
            let del = a.addButton(withTitle: L("Delete"))
            del.hasDestructiveAction = true
            a.addButton(withTitle: L("Cancel"))
            let finish: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
                guard let self, resp == .alertFirstButtonReturn else { return }
                // 开着它的标签先把没落库的结清，再归档 → 删除（顺序见 `trashBoard`）
                for t in self.workspace.readers.tabs where t.boardID == b.id { t.flushPersist() }
                self.workspace.trashBoard(id: b.id)
            }
            if let win = self.view.window { a.beginSheetModal(for: win, completionHandler: finish) } else { finish(a.runModal()) }
        })
    }

    /// 网页的右键菜单：在浏览器中打开 / 改名 / 重新导入 / 删除（进回收站）。
    private func buildWebMenu(_ m: NSMenu, web w: LibWebDoc) {
        m.addItem(ClosureMenuItem(L("Open in New Tab")) { [weak self] in self?.tabs.openWebDoc(w.id) })
        m.addItem(ClosureMenuItem(L("Open in Browser")) { [weak self] in
            guard let self else { return }
            do { try WebDocLocalServer.shared.open(webId: w.id, workspace: self.workspace, path: nil) } catch {
                self.presentNoteError(error.localizedDescription)
            }
        })
        m.addItem(.separator())
        m.addItem(ClosureMenuItem(L("Rename…")) { [weak self] in
            self?.textPrompt(title: L("Rename Web Page"), placeholder: L("Name"), initial: w.title) { name in
                self?.workspace.renameWebDoc(id: w.id, title: name)
            }
        })
        // 入口页：课件里有几个 html 时可以换一个当首页
        let htmls = w.entries.map(\.p).filter(WebAssets.isHTML).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        if htmls.count > 1 {
            let sub = NSMenu()
            for p in htmls.prefix(60) {
                let it = ClosureMenuItem(p) { [weak self] in self?.workspace.setWebDocEntry(id: w.id, entry: p) }
                it.state = p == w.entry ? .on : .off
                sub.addItem(it)
            }
            let entry = NSMenuItem(title: L("Start Page"), action: nil, keyEquivalent: "")
            entry.submenu = sub
            m.addItem(entry)
        }
        m.addItem(ClosureMenuItem(L("Re-import from Folder…")) { [weak self] in self?.onImportWebFolder(w.id) })
        m.addItem(.separator())
        m.addItem(ClosureMenuItem(L("Import Web Page Folder…")) { [weak self] in self?.onImportWebFolder(nil) })
        m.addItem(.separator())
        m.addItem(ClosureMenuItem(L("Delete…")) { [weak self] in
            guard let self else { return }
            let a = NSAlert()
            a.messageText = String(format: L("Delete “%@”?"), w.title)
            a.informativeText = L("They go to Recently Deleted and can be put back from File ▸ Recently Deleted.")
            let del = a.addButton(withTitle: L("Delete"))
            del.hasDestructiveAction = true
            a.addButton(withTitle: L("Cancel"))
            let finish: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
                guard let self, resp == .alertFirstButtonReturn else { return }
                if !self.workspace.trashWebDoc(id: w.id), let e = self.workspace.lastError { self.presentNoteError(e) }
            }
            if let win = self.view.window { a.beginSheetModal(for: win, completionHandler: finish) } else { finish(a.runModal()) }
        })
    }

    /// 改名：开着它的标签里那张「纸」的名字是会话里的真源（落库时会写回），所以两边都改。
    private func renameBoard(_ id: UUID, to name: String) {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var touched = false
        for tab in workspace.readers.tabs where tab.session.board?.id == id {
            if let i = tab.session.scratchPads.firstIndex(where: { $0.id == id }), tab.session.scratchPads[i].title != t {
                tab.session.scratchPads[i].title = t
                tab.session.scratchPads[i].updatedAt = .now
            }
            touched = true
        }
        if !touched { workspace.renameBoard(id: id, title: t) }
    }

    /// 笔记段头的右键菜单：新建、在访达里显示；引用源还能改名 / 取消引用。
    private func buildNoteSectionMenu(_ m: NSMenu, source: NoteRoot) {
        m.autoenablesItems = false
        // 引用目录在这台电脑上一条路径都不在：新建 / 在访达里显示都没处去
        let here = source.kind != .reference || source.localPath() != nil
        let new = ClosureMenuItem(L("New Note Here")) { [weak self] in
            guard let self, let ref = self.workspace.createNote(title: L("Untitled Note"), in: source.id) else { return }
            self.tabs.openMarkdown(ref)
        }
        let readOnly = workspace.isMirrorSource(source.id)      // 服务器镜像：不能往里加
        new.isEnabled = here && !readOnly
        m.addItem(new)
        let newFolder = ClosureMenuItem(L("New Folder…")) { [weak self] in
            self?.promptNewNoteFolder(source: source, parent: "")
        }
        newFolder.isEnabled = here && !readOnly
        m.addItem(newFolder)
        let reveal = ClosureMenuItem(L("Show in Finder")) { [weak self] in
            guard let url = self?.workspace.noteRootURL(source) else { return }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        reveal.isEnabled = here
        m.addItem(reveal)
        guard source.kind == .reference else { return }
        m.addItem(.separator())
        // 同一个目录在几台电脑上各在各的位置（内容由外部工具同步）：每台电脑把自己那条加进来，用本机存在的那条
        m.addItem(ClosureMenuItem(L("Add Location on This Mac…")) { [weak self] in self?.addNotesLocation(source) })
        m.addItem(locationsItem(source))
        m.addItem(.separator())
        m.addItem(ClosureMenuItem(L("Rename…")) { [weak self] in
            self?.textPrompt(title: L("Rename Folder"), placeholder: L("Display name"), initial: source.name) { name in
                self?.workspace.renameReferencedNotesFolder(id: source.id, name: name)
            }
        })
        // 转为导入：整个复制进 `Notes/`、取消引用；本机没有、也没有服务器镜像时没得复制
        let convert = ClosureMenuItem(L("Convert to Imported…")) { [weak self] in self?.convertToImported(source) }
        convert.isEnabled = here || readOnly
        m.addItem(convert)
        m.addItem(ClosureMenuItem(L("Remove Reference")) { [weak self] in
            guard let self else { return }
            let a = NSAlert()
            a.messageText = String(format: L("Stop showing “%@”?"), source.name)
            a.informativeText = String(format: L("The folder itself is not touched:\n%@"),
                                       source.paths.map { ($0 as NSString).abbreviatingWithTildeInPath }.joined(separator: "\n"))
            a.addButton(withTitle: L("Remove"))
            a.addButton(withTitle: L("Cancel"))
            guard a.runModal() == .alertFirstButtonReturn else { return }
            self.workspace.removeReferencedNotesFolder(id: source.id)
            for t in self.workspace.readers.tabs { t.closeMarkdownIfGone() }
        })
    }

    /// 「转为导入…」（2026-11-18）：引用目录整个复制进工作区 `Notes/<显示名>/`，复制全部成功才取消引用；原目录不动。
    /// 开着的笔记标签 / 小窗跟到新位置（先存盘，再搬，再同步换位置——同改名那套）。
    private func convertToImported(_ source: NoteRoot) {
        let a = NSAlert()
        a.messageText = String(format: L("Convert “%@” to imported notes?"), source.name)
        a.informativeText = String(format: L("The whole folder is copied into Notes/%@ in this workspace and the reference is removed. The original folder is not touched; later changes on either side no longer affect the other. Other devices follow after the next sync."),
                                   MarkdownImport.safeFileName(source.name))
        a.addButton(withTitle: L("Convert"))
        a.addButton(withTitle: L("Cancel"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        MarkdownDocView.flushEditors(inSource: source.id, in: workspace)
        do {
            let r = try workspace.convertReferenceToImported(id: source.id)
            if r.converted {
                // 侧栏展开记忆：引用源里开着的目录，在 `Notes/<目录名>/` 下照样开着
                let prefix = source.id + ":"
                for k in expandedFolders where k.hasPrefix(prefix) {
                    expandedFolders.insert("\(NoteRoot.workspaceID):\(r.report.folderName)/\(k.dropFirst(prefix.count))")
                }
                expandedFolders = expandedFolders.filter { !$0.hasPrefix(prefix) }
                expand(NoteRoot.workspaceRoot(name: ""), r.report.folderName)
                for m in r.moves { ReaderWindowController.noteMoved(from: m.from, to: m.to, in: workspace) }
            }
            ReaderWindowController.presentImportReport(r.report, converted: r.converted)
        } catch {
            presentNoteError(error.localizedDescription)
        }
    }

    /// 「新建文件夹…」（段头 = 源根，子目录行 = 它底下）：问名字 → 建空目录 → 上级展开，新目录就在眼前。
    /// 空目录侧栏本来就列（`refreshNotes`），往里加笔记用它自己的右键「在这里新建」。
    private func promptNewNoteFolder(source: NoteRoot, parent: String) {
        textPrompt(title: L("New Folder"), placeholder: L("Folder name"), initial: L("Untitled Folder")) { [weak self] name in
            guard let self else { return }
            self.expand(source, parent)
            guard let rel = self.workspace.createNoteFolder(named: name, in: source.id, parent: parent) else {
                if let e = self.workspace.lastError { self.presentNoteError(e) }
                return
            }
            wsLog("[MD] 新建文件夹 \(source.id):\(rel)")
        }
    }

    /// 让某个笔记目录在下一次重建侧栏时是展开的（记进展开记忆；段头本来就恒展开，`path` 为空时不用记）。
    /// 要在改动目录**之前**调：改完 `refreshNotes()` 触发的重建排在下一拍，到时按记忆展开。
    private func expand(_ source: NoteRoot, _ path: String) {
        guard !path.isEmpty else { return }
        var p = path
        // 上面几级也得开着，不然展开不到它
        while !p.isEmpty {
            expandedFolders.insert("\(source.id):\(p)")
            p = (p as NSString).deletingLastPathComponent
        }
        saveExpanded()
    }

    /// 「位置」子菜单：这个引用目录记着的每条路径，本机正在用的那条打勾；每条可以在访达里显示、移除（至少留一条）。
    private func locationsItem(_ source: NoteRoot) -> NSMenuItem {
        let here = source.localPath()
        let sub = NSMenu()
        sub.autoenablesItems = false
        for p in source.paths {
            let exists = NoteRoot.directoryExists(p)
            let shown = (p as NSString).abbreviatingWithTildeInPath
            let it = NSMenuItem(title: exists ? shown : String(format: L("%@ (not on this Mac)"), shown),
                                action: nil, keyEquivalent: "")
            it.state = p == here ? .on : .off
            let actions = NSMenu()
            actions.autoenablesItems = false
            let reveal = ClosureMenuItem(L("Show in Finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)])
            }
            reveal.isEnabled = exists
            actions.addItem(reveal)
            let remove = ClosureMenuItem(L("Remove This Location")) { [weak self] in
                self?.workspace.removeReferencedNotesLocation(id: source.id, path: p)
            }
            remove.isEnabled = source.paths.count > 1
            actions.addItem(remove)
            it.submenu = actions
            sub.addItem(it)
        }
        let parent = NSMenuItem(title: L("Locations"), action: nil, keyEquivalent: "")
        parent.submenu = sub
        return parent
    }

    /// 「添加这台电脑上的位置…」：选这台电脑上那份同步过来的目录。
    private func addNotesLocation(_ source: NoteRoot) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L("Add")
        panel.message = String(format: L("Choose where “%@” is on this Mac (the same folder, synced here by another app)."),
                               source.name)
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard let self, resp == .OK, let dir = panel.url else { return }
            switch self.workspace.addReferencedNotesLocation(id: source.id, url: dir) {
            case .added, .alreadyThere: break
            case .insideWorkspace: self.presentNoteError(L("That folder is already inside this workspace."))
            case .usedByOther(let name):
                self.presentNoteError(String(format: L("That folder is already referenced as “%@”."), name))
            }
        }
        if let win = view.window { panel.beginSheetModal(for: win, completionHandler: done) } else { done(panel.runModal()) }
    }

    private func presentNoteError(_ text: String) {
        let a = NSAlert()
        a.messageText = L("Could not complete that")
        a.informativeText = text
        a.addButton(withTitle: L("OK"))
        a.runModal()
    }

    /// 右键的作用对象：被点者在选中集内 → 整个选中集；否则仅被点者（macOS 惯例）。
    private func targets(for id: String) -> Set<String> {
        let sel = selectedDocIDs()
        return sel.contains(id) ? sel : [id]
    }

    private func buildDocMenu(_ m: NSMenu, doc: LibDocument) {
        let targets = targets(for: doc.id)
        m.autoenablesItems = false
        m.addItem(ClosureMenuItem(L("Open in New Tab")) { [weak self] in self?.tabs.openDocShared(doc.id, independent: true) })
        m.addItem(.separator())
        // 服务器工作区（§13.8 / §13.15）：下载（多选时只算其中没下载的，都在下了就灰掉）/ 保持离线（勾选项，本设备的偏好）/
        // 移除本机文件（服务器确认有了才删）。本地工作区没有这几项。
        if workspace.isServerWorkspace {
            let sync = ServerSyncCoordinator.shared
            let ids = workspace.documents.map(\.id).filter { targets.contains($0) }
            let idle = ids.filter { sync.downloadProgress(workspace, documentId: $0) == nil }
            let pending = idle.filter { !workspace.hasLocalFileCached($0) }
            let dl = item(L("Download from Server"), "icloud.and.arrow.down") { [weak self] in self?.download(pending) }
            dl.isEnabled = !pending.isEmpty
            m.addItem(dl)
            let keptCount = ids.filter { sync.isKeptOffline(workspace, documentId: $0) }.count
            let keep = item(L("Keep Offline"), "arrow.down.circle") { [weak self] in
                self?.setKeepOffline(ids, on: keptCount < ids.count)
            }
            keep.state = keptCount == 0 ? .off : keptCount == ids.count ? .on : .mixed
            m.addItem(keep)
            let removable = idle.filter { workspace.hasLocalFileCached($0) }
            let rm = item(L("Remove Local File…"), "xmark.circle") { [weak self] in self?.confirmRemoveLocal(removable) }
            rm.isEnabled = !removable.isEmpty
            m.addItem(rm)
            m.addItem(.separator())
        }
        if targets.count == 1 {
            m.addItem(item(L("Open in New Window"), "macwindow.badge.plus") { [weak self] in self?.onOpenInNewWindow(doc.id) })
            // 改的是库里的书名（侧栏 / 标签 / 窗口标题显示的那个），磁盘上的文件名不动（2026-11-02 用户要求）
            m.addItem(item(L("Rename…"), "pencil") { [weak self] in
                self?.textPrompt(title: L("Rename Document"), placeholder: L("Document name"), initial: doc.title) { raw in
                    let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty, name != doc.title else { return }
                    self?.workspace.rename(documentId: doc.id, title: name)
                }
            })
        }
        // 边界上 / 跨分组混选时灰掉而不是隐藏（忽隐忽现比灰着更难用）
        let up = item(L("Move Up"), "arrow.up") { [weak self] in self?.moveSelection(targets, up: true) }
        up.isEnabled = canMove(targets, up: true)
        let down = item(L("Move Down"), "arrow.down") { [weak self] in self?.moveSelection(targets, up: false) }
        down.isEnabled = canMove(targets, up: false)
        m.addItem(up)
        m.addItem(down)
        m.addItem(.separator())
        let groupMenu = NSMenu()
        if targets.contains(where: { workspace.document(id: $0)?.group.isEmpty == false }) {
            groupMenu.addItem(item(L("No Group"), "circle.dashed") { [weak self] in self?.workspace.setGroup(ids: targets, group: "") })
        }
        for g in workspace.groups {
            groupMenu.addItem(ClosureMenuItem(g) { [weak self] in self?.workspace.setGroup(ids: targets, group: g) })
        }
        groupMenu.addItem(.separator())
        groupMenu.addItem(item(L("New Group…"), "plus") { [weak self] in self?.promptGroup(newFor: Array(targets)) })
        let groupParent = item(L("Move to Group"), "folder") {}
        groupParent.submenu = groupMenu
        m.addItem(groupParent)
        if targets.count == 1 {
            if workspace.currentFilePath(documentId: doc.id) != nil {
                m.addItem(item(L("Show in Finder"), "folder") { [weak self] in self?.workspace.revealInFinder(documentId: doc.id) })
            }
            m.addItem(item(L("Show Workspace in Finder"), "folder.badge.gearshape") { [weak self] in
                self?.workspace.revealWorkspaceInFinder()
            })
            m.addItem(.separator())
            if workspace.isInWorkspace(doc.id) {
                m.addItem(item(L("Remove from Workspace"), "folder.badge.minus") { [weak self] in
                    self?.workspace.removeFromWorkspace(documentId: doc.id)
                })
            } else {
                m.addItem(item(L("Copy into Workspace"), "folder.badge.plus") { [weak self] in
                    self?.workspace.copyToWorkspace(documentId: doc.id)
                })
            }
            let others = workspace.documents.filter { $0.id != doc.id }
            if !others.isEmpty {
                let sub = NSMenu()
                for target in others {
                    sub.addItem(ClosureMenuItem(target.title) { [weak self] in self?.confirmMerge(source: doc, target: target) })
                }
                let link = item(L("Link as Same Document"), "link") {}
                link.submenu = sub
                m.addItem(link)
            }
        }
        m.addItem(.separator())
        m.addItem(item(L("Delete"), "trash") { [weak self] in
            self?.confirmDelete(Array(targets))
        })
    }

    /// 从服务器下载（几本一起下）；进度显示在各自那一行上，没下成的最后一起说。
    private func download(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        let ws = workspace
        Task { @MainActor [weak self] in
            var failed: [(title: String, message: String)] = []
            await withTaskGroup(of: (title: String, message: String)?.self) { group in
                for id in ids {
                    group.addTask { @MainActor in
                        do {
                            try await ServerSyncCoordinator.shared.downloadPDF(ws, documentId: id)
                            return nil
                        } catch {
                            return (ws.document(id: id)?.title ?? id, error.localizedDescription)
                        }
                    }
                }
                for await r in group { if let r { failed.append(r) } }
            }
            guard let self, !failed.isEmpty else { return }
            let a = NSAlert()
            if failed.count == 1, let f = failed.first {
                a.messageText = String(format: L("Couldn’t download “%@”"), f.title)
                a.informativeText = f.message
            } else {
                a.messageText = L("Some documents couldn’t be downloaded")
                a.informativeText = failed.map { "\($0.title): \($0.message)" }.joined(separator: "\n")
            }
            a.addButton(withTitle: L("OK"))
            if let win = self.view.window { a.beginSheetModal(for: win, completionHandler: nil) } else { a.runModal() }
        }
    }

    /// 勾上 / 取消「保持离线」：勾上时本机还没有的马上下（同「从服务器下载」，没下成的告诉用户）。
    private func setKeepOffline(_ ids: [String], on: Bool) {
        download(ServerSyncCoordinator.shared.setKeepOffline(workspace, ids: Set(ids), on: on))
    }

    /// 「移除本机文件…」：正开着的先拦下（让用户先关）；确认后逐本让服务器确认有同一份再删（`removeLocalFile`），没删成的最后一起说。
    private func confirmRemoveLocal(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        let ws = workspace
        let title = { (id: String) in ws.document(id: id)?.title ?? id }
        let finishAlert: (NSAlert, ((NSApplication.ModalResponse) -> Void)?) -> Void = { [weak self] a, done in
            if let win = self?.view.window { a.beginSheetModal(for: win, completionHandler: done) } else { done?(a.runModal()) }
        }
        let open = ids.filter { ServerSyncCoordinator.isShowing(ws, $0) }
        if !open.isEmpty {
            let a = NSAlert()
            a.messageText = L("Close these books first")
            a.informativeText = String(format: L("They’re open in a tab or the reference window, so their files can’t be removed now: %@"),
                                       open.map(title).joined(separator: "、"))
            a.addButton(withTitle: L("OK"))
            finishAlert(a, nil)
            return
        }
        let a = NSAlert()
        a.messageText = ids.count == 1 ? String(format: L("Remove the PDF of “%@” from this Mac?"), title(ids[0]))
            : String(format: L("Remove the PDFs of %d books from this Mac?"), ids.count)
        var text = L("The server keeps its copy, and notes and ink aren’t affected. You can download it again at any time. Each file is removed only after the server confirms it has the same file; it won’t be downloaded automatically afterwards.")
        if ids.contains(where: { ServerSyncCoordinator.shared.isKeptOffline(ws, documentId: $0) }) {
            text += "\n\n" + L("“Keep Offline” is turned off for them.")
        }
        a.informativeText = text
        a.addButton(withTitle: L("Remove")).hasDestructiveAction = true
        a.addButton(withTitle: L("Cancel"))
        finishAlert(a) { resp in
            guard resp == .alertFirstButtonReturn else { return }
            Task { @MainActor in
                var failed: [(title: String, message: String)] = []
                for id in ids {
                    do { try await ServerSyncCoordinator.shared.removeLocalFile(ws, documentId: id) } catch {
                        failed.append((title(id), error.localizedDescription))
                    }
                }
                ws.objectWillChange.send()     // 「保持离线」的标记也要跟着去掉
                guard !failed.isEmpty else { return }
                let b = NSAlert()
                if failed.count == 1, let f = failed.first {
                    b.messageText = String(format: L("Couldn’t remove the file of “%@”"), f.title)
                    b.informativeText = f.message
                } else {
                    b.messageText = L("Some files weren’t removed")
                    b.informativeText = failed.map { "\($0.title): \($0.message)" }.joined(separator: "\n")
                }
                b.addButton(withTitle: L("OK"))
                finishAlert(b, nil)
            }
        }
    }

    /// 删除文档：**先确认，再移入回收站**（`BACKUP-PLAN.md §2.4`）。
    ///
    /// 2026-09-21 之前这里是点一下直接 `DELETE FROM document`，`note` / `ink_layer` / `scratch_pad`
    /// 全部级联删掉且没有任何撤销路径 —— 手滑一下就是一篇书的全部笔迹。
    private func confirmDelete(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        let a = NSAlert()
        let titles = ids.compactMap { workspace.document(id: $0)?.title }
        a.messageText = ids.count == 1
            ? String(format: L("Delete “%@”?"), titles.first ?? "")
            : String(format: L("Delete %d documents?"), ids.count)
        var lines = ids.compactMap { workspace.deletionSummary(documentId: $0) }.filter { !$0.isEmpty }
        lines.append(L("They go to Recently Deleted and can be put back from File ▸ Recently Deleted."))
        // 删 PDF 不删题（`EXERCISE-PLAN.md §33`）：有题的话说清楚题会留下、去哪了
        let kept = ids.reduce(0) { $0 + (workspace.exerciseSummary.byDocument[$1] ?? 0) }
        if kept > 0 {
            lines.append(String(format: L("The %d exercise(s) are kept: they move to a group named after the book, without the link to the PDF."), kept))
        }
        a.informativeText = lines.joined(separator: "\n")
        let del = a.addButton(withTitle: L("Delete"))
        del.hasDestructiveAction = true
        a.addButton(withTitle: L("Cancel"))
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard let self, resp == .alertFirstButtonReturn else { return }
            for id in ids { self.workspace.trashDocument(id: id) }
        }
        if let win = view.window { a.beginSheetModal(for: win, completionHandler: finish) } else { finish(a.runModal()) }
    }

    private func item(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> NSMenuItem {
        let i = ClosureMenuItem(title, action: action)
        i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return i
    }

    // MARK: 手动排序（同一分组段内上移 / 下移，多选整批）

    private func sameGroup(_ ids: Set<String>) -> String? {
        let groups = Set(ids.compactMap { workspace.document(id: $0)?.group })
        return groups.count == 1 ? groups.first : nil
    }

    private func canMove(_ ids: Set<String>, up: Bool) -> Bool {
        guard let g = sameGroup(ids) else { return false }
        let section = docsInOrder.filter { $0.group == g }
        let idxs = section.indices.filter { ids.contains(section[$0].id) }
        guard let first = idxs.first, let last = idxs.last else { return false }
        return up ? first > 0 : last < section.count - 1
    }

    private func moveSelection(_ ids: Set<String>, up: Bool) {
        guard let g = sameGroup(ids) else { return }
        var section = docsInOrder.filter { $0.group == g }
        let idxs = section.indices.filter { ids.contains(section[$0].id) }
        guard let first = idxs.first, let last = idxs.last else { return }
        if up {
            guard first > 0 else { return }
            let neighbor = section.remove(at: first - 1)
            section.insert(neighbor, at: last)
        } else {
            guard last < section.count - 1 else { return }
            let neighbor = section.remove(at: last + 1)
            section.insert(neighbor, at: first)
        }
        var all = docsInOrder
        var it = section.makeIterator()
        for i in all.indices where all[i].group == g {
            if let d = it.next() { all[i] = d }
        }
        workspace.reorderDocuments(all.map(\.id))
    }

    // MARK: 弹窗

    private func textPrompt(title: String, placeholder: String, initial: String, done: @escaping (String) -> Void) {
        guard let win = view.window else { return }
        let a = NSAlert()
        a.messageText = title
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = placeholder
        field.stringValue = initial
        a.accessoryView = field
        a.addButton(withTitle: L("OK"))
        a.addButton(withTitle: L("Cancel"))
        a.window.initialFirstResponder = field
        a.beginSheetModal(for: win) { resp in
            if resp == .alertFirstButtonReturn { done(field.stringValue) }
        }
    }

    func renameWorkspace() {
        textPrompt(title: L("Rename Workspace"), placeholder: L("Name"), initial: workspace.name) { [weak self] name in
            self?.workspace.rename(name)
        }
    }

    private func promptGroup(newFor ids: [String]) {
        textPrompt(title: L("New Group"), placeholder: L("Group Name"), initial: "") { [weak self] raw in
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return }
            self?.workspace.setGroup(ids: ids, group: name)
        }
    }

    private func promptGroup(rename old: String) {
        textPrompt(title: String(format: L("Rename Group “%@”"), old), placeholder: L("Group Name"), initial: old) { [weak self] raw in
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name != old else { return }
            self?.workspace.renameGroup(from: old, to: name)
        }
    }

    private func confirmMerge(source: LibDocument, target: LibDocument) {
        guard let win = view.window else { return }
        let a = NSAlert()
        a.messageText = L("Link as Same Document")
        a.informativeText = String(format: L("“%@” becomes another version of “%@”; their notes merge and it leaves the list."),
                                   source.title, target.title)
        let ok = a.addButton(withTitle: String(format: L("Merge into “%@”"), target.title))
        ok.hasDestructiveAction = true
        a.addButton(withTitle: L("Cancel"))
        a.beginSheetModal(for: win) { [weak self] resp in
            guard let self, resp == .alertFirstButtonReturn else { return }
            self.workspace.mergeDocuments(sourceId: source.id, intoTargetId: target.id)
            if self.tabs.tab.docID == source.id { _ = self.tabs.open(target.id) }
        }
    }

    /// 删的是 GB 级数据、还可能带着没同步回来的笔迹 —— 必须确认一次，且把后果说清楚。
    func confirmDropMirror() {
        guard let win = view.window else { return }
        let a = NSAlert()
        a.messageText = L("Delete the offline copy?")
        a.informativeText = L("Anything written offline that hasn’t been synced back goes with it. To keep those, open the offline copy first and sync to the source.")
        let del = a.addButton(withTitle: L("Delete"))
        del.hasDestructiveAction = true
        a.addButton(withTitle: L("Cancel"))
        a.beginSheetModal(for: win) { [weak self] resp in
            if resp == .alertFirstButtonReturn { self?.dropMirror() }
        }
    }

    private func dropMirror() {
        guard let folder = workspace.folder,
              let p = registry.mirrorPath(forSource: folder, id: workspace.workspaceId) else { return }
        let url = URL(fileURLWithPath: p)
        workspace.forgetMirror(at: url)
        registry.setMirror(nil, forSource: folder, id: workspace.workspaceId)
        notice = nil
        reload("移除离线副本")
        // 几 GB 的 removeItem 放后台；记录已摘干净，界面立刻就对
        DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(at: url) }
    }

    private func checkMissingRecent() {
        guard let name = registry.missingRecentName, isKeyWindow, let win = view.window else { return }
        registry.missingRecentName = nil
        let a = NSAlert()
        a.messageText = L("Workspace Not Found")
        a.informativeText = String(format: L("“%@” could not be found. It has been removed from your recent workspaces."), name)
        a.addButton(withTitle: L("OK"))
        a.beginSheetModal(for: win)
    }

    // 离线副本的两张面板：以 sheet 弹出，关掉时重算提示
    func presentMakeMirror() {
        let vc = MakeMirrorController(workspace: workspace)
        vc.onDismiss = { [weak self] in self?.refreshNotice() }
        presentAsSheet(vc)
    }

    // 兜底那两张面板（`BACKUP-PLAN.md`）：回收站 / 工作区备份

    /// 认领一条「弹面板」的通知：`object` 带工作区路径 = 点名给某个工作区（设置窗发的，
    /// 认领到要把自己这扇窗提到前面，否则 sheet 弹在设置窗背后没人看得见）；
    /// `object` 为空 = 菜单发的，key 窗口认领。
    func presentTrash() {
        let vc = TrashSheetController(workspace: workspace)
        presentAsSheet(vc)
    }

    func presentBackups() {
        let vc = BackupsSheetController(workspace: workspace)
        presentAsSheet(vc)
    }

    func presentSync(_ side: MirrorSyncController.Side, switchTo: URL?) {
        let vc = MirrorSyncController(workspace: workspace, side: side,
                                      onSynced: switchTo.map { src in { [weak self] _ in self?.switchBack(to: src) } })
        vc.onDismiss = { [weak self] in self?.refreshNotice() }
        presentAsSheet(vc)
    }

    // MARK: 离线副本提示（逻辑同原版）

    private func refreshNotice() {
        guard !noticeBusy else { noticePending = true; return }
        guard let folder = workspace.folder else { setNotice(nil); return }
        let epoch = noticeEpoch
        let ws = workspace
        if workspace.isMirror {
            guard let id = workspace.mirrorSourceId else { setNotice(nil); return }
            noticeBusy = true
            let recents = registry.recents.map { URL(fileURLWithPath: $0.sourcePath) }
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let src = WorkspaceManager.findMirrorSource(id: id, recents: recents)
                DispatchQueue.main.async {
                    guard let self else { return }
                    if epoch == self.noticeEpoch { self.setNotice(src.map { .sourceBack($0, nil) }) }
                }
                guard let src else { DispatchQueue.main.async { self?.finishNotice() }; return }
                let n = (try? ws.mirrorDryRun(sourceFolder: src))?.plan.changes.count ?? 0
                DispatchQueue.main.async {
                    guard let self else { return }
                    if epoch == self.noticeEpoch { self.setNotice(.sourceBack(src, n)) }
                    self.finishNotice()
                }
            }
        } else if let p = registry.mirrorPath(forSource: folder, id: workspace.workspaceId) {
            noticeBusy = true
            let mirror = URL(fileURLWithPath: p)
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let pending = ws.autoPushToMirror(mirrorFolder: mirror) ?? 0
                DispatchQueue.main.async {
                    guard let self else { return }
                    if epoch == self.noticeEpoch { self.setNotice(pending > 0 ? .unsynced(mirror, pending) : nil) }
                    self.finishNotice()
                }
            }
        } else {
            setNotice(nil)
        }
    }

    private func setNotice(_ n: Notice?) {
        // 没变就不重建（切到别的 App、插拔盘、加删书都会来一遍；2026-11-28 采样：开着几个标签就整棵重建几遍）
        guard n != notice else { return }
        notice = n
        if isFrontTab { reload("提示条变了") } else { reloadDeferred = true }
    }

    private func finishNotice() {
        noticeBusy = false
        if noticePending { noticePending = false; refreshNotice() }
    }

    private func volumeWentAway(_ vol: URL?, settled: Bool) {
        noticeEpoch += 1
        if noticeOn(vol) { setNotice(nil) }
        if settled { refreshNotice() }
    }

    private func noticeOn(_ vol: URL?) -> Bool {
        let target: URL?
        switch notice {
        case .sourceBack(let src, _): target = src
        case .unsynced(let mirror, _): target = mirror
        case .none: return false
        }
        guard let vol, let target else { return true }
        let prefix = vol.standardizedFileURL.path
        return target.standardizedFileURL.path == prefix || target.standardizedFileURL.path.hasPrefix(prefix + "/")
    }

    /// 切回源盘：先开源盘那扇窗，再关副本这扇（次序不能反）。
    private func switchBack(to src: URL) {
        onOpenRecent(src)
        registry.requestActivation(forWorkspace: src)
        if let mirror = workspace.folder { registry.evacuate(mirror) }
    }
}

/// 侧栏的大纲视图：多一道「这几行能不能拖起来」（`SIDEBAR-DRAG-PLAN.md`）。
final class SidebarOutlineView: NSOutlineView {
    var canDrag: (IndexSet, NSPoint) -> Bool = { _, _ in true }
    /// 空格：选中的是图片就开 / 关快速查看（同访达）。返回 false = 不归它管，照常处理。
    var onSpace: () -> Bool = { false }
    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " ", event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
           onSpace() { return }
        super.keyDown(with: event)
    }
    override func canDragRows(with rowIndexes: IndexSet, at mouseDownPoint: NSPoint) -> Bool {
        canDrag(rowIndexes, mouseDownPoint) && super.canDragRows(with: rowIndexes, at: mouseDownPoint)
    }
}

/// 侧栏里的一个节点（`NSOutlineView` 要引用类型的 item）。
final class SidebarNode: NSObject {
    enum Kind {
        case notice(SidebarViewController.Notice)
        case section(group: String?, title: String)
        case doc(LibDocument)
        /// Markdown 笔记（v15，`MARKDOWN-NOTES-PLAN.md`）。与 PDF **并列列在侧栏**，
        /// 但身份是「源 + 源内相对路径」而不是库里的行——所以这里是单独一个 case，
        /// `docID` 仍然只给 PDF（`targets(for:)` / 拖拽排序 / 分组都只认 PDF）。
        case md(NoteItem)
        /// 笔记的**子目录**（多级，2026-09-20 用户要求）。不可选中，只能展开。
        case noteFolder(source: NoteRoot, folder: NoteFolder)
        /// 笔记目录里的图片（用户 2026-11-17）：点了用系统快速查看打开，不开标签。
        case image(NoteRef)
        /// 一个笔记源的段头（内建 `Notes/` 或引用进来的外部目录）。
        case noteSection(source: NoteRoot, folder: NoteFolder)
        /// 画板笔记（v16，`BOARD-NOTE-PLAN.md`）与它们的段头。
        case board(BoardNote)
        case boardSection
        /// 网页（静态 HTML 课件，`WEB-DOC-PLAN.md`）与它们的段头。
        case web(LibWebDoc)
        case webSection
        /// 习题（v20，`EXERCISE-PLAN.md §4.1`）：一个范围一行（全部 / 错题本 / 收藏 / 每篇有题的文档），
        /// 行尾是「已做 / 共」（§16；`done` 为 nil 的错题本那一支只显示题数）。
        case exercise(ExerciseScope, title: String, count: Int, done: Int?)
        case exerciseSection
        /// 日程（v26，`SCHEDULE-PLAN.md §4`）：最上面一行，点了打开日程标签。
        case schedule
    }
    /// 只在「已做」的数就地更新时改（`refreshExerciseDoneRows`），其余一律整棵重建换新节点。
    fileprivate(set) var kind: Kind
    var children: [SidebarNode] = []

    init(kind: Kind) { self.kind = kind }

    var isSection: Bool {
        switch kind {
        case .section, .noteSection, .boardSection, .exerciseSection, .webSection: return true
        default: return false
        }
    }
    /// 展开后默认摊开的层（段头与子目录）。
    var isExpandable: Bool {
        switch kind {
        case .section, .noteSection, .noteFolder, .boardSection, .exerciseSection, .webSection: return true
        case .exercise: return !children.isEmpty
        default: return false
        }
    }
    var docID: String? { if case .doc(let d) = kind { return d.id } else { return nil } }
    var note: NoteItem? { if case .md(let n) = kind { return n } else { return nil } }
    var board: BoardNote? { if case .board(let b) = kind { return b } else { return nil } }
    /// 选中键（三类条目在同一张表里，得能区分）。与 `DocTabModel.rowID` 同口径。
    var rowID: String? {
        if let n = note { return "md:" + n.ref.key }
        if case .image(let r) = kind { return "img:" + r.key }
        if let b = board { return BoardNote.rowPrefix + b.id.uuidString }
        if case .exercise(let scope, _, _, _) = kind { return scope.rowID }
        if case .schedule = kind { return ScheduleFocus.rowID }
        if case .web(let w) = kind { return LibWebDoc.rowPrefix + w.id }
        return docID
    }
}

/// 书库里一本书的那一行：图标 + 书名；服务器工作区里正在下载的书，行尾多一个圆形进度 + 百分比
/// （2026-10-29 用户要求「下载进度显示在条目上」）。进度变了就地改（`setDownload`），不重建行。
private final class DocRowCell: NSTableCellView {
    let docID: String
    private let ring = NSProgressIndicator()
    private let percent = NSTextField(labelWithString: "")

    init(docID: String, symbol: String, title: String, dim: Bool, kept: Bool = false, tip: String?) {
        self.docID = docID
        super.init(frame: .zero)
        // 「保持离线」的标记（服务器工作区，§13.15）：行尾一个小图标，玻璃底上用 `labelColor`（红线 ④）
        let keptMark = NSImageView(image: NSImage(systemSymbolName: "arrow.down.circle",
                                                  accessibilityDescription: L("Kept offline")) ?? NSImage())
        keptMark.contentTintColor = .labelColor
        keptMark.isHidden = !kept
        let img = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        img.contentTintColor = dim ? .secondaryLabelColor : nil
        let t = NSTextField(labelWithString: title)
        t.lineBreakMode = .byTruncatingTail
        t.textColor = dim ? .secondaryLabelColor : .labelColor
        t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        t.setContentHuggingPriority(.defaultLow, for: .horizontal)   // 书名撑满，进度靠行尾
        imageView = img
        textField = t
        toolTip = tip
        ring.style = .spinning
        ring.isIndeterminate = false
        ring.controlSize = .small
        ring.minValue = 0
        ring.maxValue = 1
        // 玻璃底上的字一律 `labelColor`（红线 ④）
        percent.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        percent.textColor = .labelColor
        percent.alignment = .right
        percent.stringValue = "100%"   // 按最宽的量好宽度，位数变了圆环不跟着挪
        let percentWidth = ceil(percent.intrinsicContentSize.width)
        for v in [keptMark, ring, percent] as [NSView] {
            v.setContentCompressionResistancePriority(.required, for: .horizontal)
            v.setContentHuggingPriority(.required, for: .horizontal)
        }
        let stack = NSStackView(views: [img, t, keptMark, ring, percent])
        stack.distribution = .fill
        stack.spacing = 6
        stack.setCustomSpacing(4, after: ring)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            img.widthAnchor.constraint(equalToConstant: 16),
            keptMark.widthAnchor.constraint(equalToConstant: 14),
            ring.widthAnchor.constraint(equalToConstant: 16),
            ring.heightAnchor.constraint(equalToConstant: 16),
            percent.widthAnchor.constraint(equalToConstant: percentWidth),
        ])
        setDownload(nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    /// nil = 没在下（进度与百分比都藏起来，书名占满整行）。
    func setDownload(_ fraction: Double?) {
        ring.isHidden = fraction == nil
        percent.isHidden = fraction == nil
        guard let fraction else { return }
        ring.doubleValue = fraction
        percent.stringValue = String(format: "%d%%", Int(fraction * 100))
    }
}

// MARK: - 图片：系统快速查看（用户 2026-11-17：侧栏展示笔记目录里的图片；2026-12-03 起单击开成标签，快速查看只留空格 / 右键）

extension SidebarViewController: QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    func imageURL(_ ref: NoteRef) -> URL? { workspace.noteFileURL(ref) }

    /// 选中的图片（按行序）。
    func selectedImageURLs() -> [URL] {
        outline.selectedRowIndexes.compactMap { row -> URL? in
            guard let n = outline.item(atRow: row) as? SidebarNode, case .image(let ref) = n.kind else { return nil }
            return imageURL(ref)
        }
    }

    func showQuickLook() {
        guard !selectedImageURLs().isEmpty, let panel = QLPreviewPanel.shared() else { return }
        view.window?.makeFirstResponder(outline)   // 面板沿响应链找数据源，起点是侧栏
        if panel.isVisible { panel.reloadData() } else { panel.makeKeyAndOrderFront(nil) }
    }

    /// 面板开着时选中变了：换成新选中的图；选中里没有图了就关掉。
    func refreshQuickLook() {
        guard QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible,
              panel.dataSource === self else { return }
        if selectedImageURLs().isEmpty { panel.orderOut(nil) } else { panel.reloadData() }
    }

    /// 空格：开着就关、没开就开（只在选中有图片时接管）。
    func toggleQuickLook() -> Bool {
        guard !selectedImageURLs().isEmpty else { return false }
        if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible {
            panel.orderOut(nil)
        } else {
            showQuickLook()
        }
        return true
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { !selectedImageURLs().isEmpty }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
        panel.delegate = self
    }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { selectedImageURLs().count }
    }
    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated {
            let urls = selectedImageURLs()
            return urls.indices.contains(index) ? urls[index] as NSURL : nil
        }
    }
    /// 面板是 key 时按上下键：交给侧栏换选中（同访达），面板跟着换图。
    nonisolated func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        MainActor.assumeIsolated {
            guard event.type == .keyDown, [125, 126].contains(event.keyCode) else { return false }
            outline.keyDown(with: event)
            return true
        }
    }
}

#if DEBUG
// MARK: - 自测用的访问口（`Sources/SelfTest/`，只在 Debug 包里有）
extension SidebarViewController {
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
}
#endif
