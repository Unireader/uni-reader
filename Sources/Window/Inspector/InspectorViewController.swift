import AppKit
import Combine
import UniCore
import UniStore

/// 右侧 Inspector（AppKit 版，替代 SwiftUI `InspectorView`，内容与行为逐项同原版）：
/// 顶部系统分段切「信息 / 缩略图 / 目录 / 笔记 / Agent」；笔记页再分几个二级分区（记在 `inspectorNotesSection`）。
/// 只刷新看得见的那一页；会话变化合并到下一拍刷一次，且各页按「数据签名」没变就不重建。
/// 「Agent」页 = 本窗口的 Agent 对话（2026-09-19 起 Agent 面板只住在这里）；设置里关掉 Agent 就没有这一段。
/// 「关联」页（2026-11-12，`KNOWLEDGE-LINKS-PLAN.md §5`）：这一页 / 这篇笔记链到哪、被谁引用；PDF 与 Markdown 标签都有。
/// 「今天」页（2026-11-13，`SCHEDULE-PLAN.md §4.4`）：今天的日程 + 过期没做完的，读书时直接打勾、加一件；不挑标签种类。
@MainActor
final class InspectorViewController: NSViewController {
    let tabs: TabsModel
    let workspace: WorkspaceManager
    /// 切了页（阅读窗口据此刷工具栏 Agent 开关的按下态）。
    var onTabChange: () -> Void = {}
    /// 点一条笔记的「编辑 / 查看」：交给同一扇窗口的阅读区（`ReaderWindowController` 接上）。
    var onNoteCommand: (NoteCommand, UUID) -> Void = { _, _ in }
    var currentTab: InspectorTab { tab }

    private let tabControl = NSSegmentedControl()
    private let sectionControl = NSSegmentedControl()
    private let pageHost = NSView()
    private let listScroll = NSScrollView()
    let listStack = FlippedStackView()
    private let thumbs = ThumbnailListNSView()
    private let toc = TOCOutlineView()
    private let noteToc = NoteOutlineView()
    private let tocAddBookmark = NSButton()
    /// 目录页左下角的下拉：显示自建 / PDF 目录、加目录项、从 PDF 目录复制、清空（`TOC-REVIEW-PLAN.md §2.3`）。
    private let tocMenu = NSPopUpButton(frame: .zero, pullsDown: true)
    private lazy var tocMenuFeeder = MenuFeeder { [weak self] m in self?.fillTOCMenu(m) }
    private let tocPage = NSView()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")
    let agentPage = NSView()
    var agentView: AgentChatsView?
    let agentPlaceholder = PlaceholderView()

    var tab: InspectorTab = .info
    /// 顶部分段此刻有哪几页（Agent 关掉时没有最后那段）。
    private var tabList: [InspectorTab] = []
    private var bag = Set<AnyCancellable>()
    /// 同一拍合并刷新；到点时已经收起 / 在后台就只记一笔（`refreshDeferred`）。
    private lazy var refresher = CoalescedRefresh { [weak self] in
        guard let self else { return }
        guard self.isShowing else { self.refreshDeferred = true; return }
        self.refresh()
    }
    /// 看不见时（收起 / 不是最前面的标签 / 还没进窗口）攒下的刷新，露面时补（`flushIfShowing`）。
    private var refreshDeferred = false
    /// 「今天」页要重读日程（只看日程通知 / 工作区变化 / 切到这一页；会话的变化与它无关，翻页写字都不该查库）。
    var todayDirty = true
    /// 笔迹按页汇总过时了（写了笔、换了文档），下次笔迹分区露面时再查。
    private var inkSummariesStale = true
    /// 信息页「进度」那一格：翻页只改它的文字，不整列重建。
    weak var progressValue: NSTextField?
    var lastSignature = ""
    var inkSummaries: [InkPageSummary] = []
    private var inkLoadToken = 0
    var inkExpanded = true
    var variants: [LibVariant] = []
    var locations: [LibLocation] = []
    private var locationsDoc: String?
    /// 还没建成视图的条目（滚到哪建到哪，见 `appendBatch`）。
    private var pendingItems: [() -> NSView] = []
    /// 这一屏已经建出来的条目数；重建列表时照这个数补回去，免得改一条笔记就被拽回第一批。
    private var loadedItems = 0
    /// 重建列表时至少要补回的条目数（见 `rebuild`）。
    private var restoreTarget = 0
    /// 下一拍已经排了建批的活，别重复排。
    private var batchScheduled = false
    /// 一拍建多少条（实测一张卡片 ≈1.4ms 构造 + 布局，12 条一拍 ≈17ms，不掉帧）。
    private static let batchSize = 12

    /// 回顾分区的筛选（全 App 一份，只在内存）。
    static var reviewFilter = ReviewFilter()
    /// 整个工作区的回顾点（只在「整个工作区」范围时读；收到工作区事件 `.reviewMarksChanged` 作废）。
    var allReviewsCache: [ReviewMark]?

    private static let sectionKey = "inspectorNotesSection"
    var notesSection: NotesSection {
        get {
            NotesSection(rawValue: UserDefaults.standard.string(forKey: Self.sectionKey) ?? "") ?? .text
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: Self.sectionKey) }
    }
    private let sections = NotesSection.allCases

    init(tabs: TabsModel, workspace: WorkspaceManager) {
        self.tabs = tabs
        self.workspace = workspace
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    var session: DocSession { tabs.tab.session }
    var documentId: String? { tabs.tab.docID }

    // MARK: 视图

    override func loadView() {
        let root = FlippedView()
        installSegmentControls()
        installList()
        installContentsPage()
        emptyLabel.alignment = .center
        emptyLabel.textColor = .labelColor
        for v in [tabControl, sectionControl, pageHost, emptyLabel] as [NSView] { root.addSubview(v) }
        for v in [listScroll, thumbs, tocPage, agentPage] as [NSView] { pageHost.addSubview(v) }
        agentPlaceholder.set(symbol: "folder", title: L("No Workspace"), detail: L("Open a workspace to talk to the agent about it."))
        view = root
        installObservers()
        applyTab()
    }

    /// 顶部切页的分段与笔记页里切分区的分段（macOS 27 起 `role = .tabs`，液态玻璃由系统画）。
    private func installSegmentControls() {
        tabControl.segmentDistribution = .fillEqually
        tabControl.trackingMode = .selectOne
        // 顶部分段 = 切页的标签（Xcode 的 Inspector 同款）：macOS 27 起用 `role = .tabs`，
        // 选中块的液态玻璃滑动由系统画，我们不自绘（用户 2026-09-20）。
        if #available(macOS 27.0, *) { tabControl.role = .tabs }
        tabControl.target = self
        tabControl.action = #selector(tabChanged)
        rebuildTabControl()
        sectionControl.segmentCount = sections.count
        for (i, s) in sections.enumerated() {
            sectionControl.setImage(NSImage(systemSymbolName: s.icon, accessibilityDescription: s.title), forSegment: i)
            sectionControl.setToolTip(s.title, forSegment: i)
        }
        sectionControl.segmentDistribution = .fillEqually
        sectionControl.trackingMode = .selectOne
        if #available(macOS 27.0, *) { sectionControl.role = .tabs }   // 与顶部分段同款液态玻璃
        sectionControl.target = self
        sectionControl.action = #selector(sectionChanged)
    }

    /// 各页共用的那张竖排列表（滚到哪建到哪，见「列表分页」）。
    private func installList() {
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 8
        listStack.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 16, right: 16)
        listScroll.documentView = listStack
        listScroll.drawsBackground = false
        listScroll.hasVerticalScroller = true
        listScroll.autohidesScrollers = true
        listStack.translatesAutoresizingMaskIntoConstraints = false
        listStack.widthAnchor.constraint(equalTo: listScroll.contentView.widthAnchor).isActive = true
        listScroll.contentView.postsBoundsChangedNotifications = true
    }

    /// 目录页：加书签、目录菜单、PDF 目录与笔记大纲，以及它们的点选回调。
    private func installContentsPage() {
        tocAddBookmark.title = L("Add Bookmark")
        tocAddBookmark.image = NSImage(systemSymbolName: "bookmark", accessibilityDescription: nil)
        tocAddBookmark.imagePosition = .imageLeading
        tocAddBookmark.isBordered = false
        tocAddBookmark.contentTintColor = .labelColor   // 红线：玻璃底上别用次要色
        tocAddBookmark.target = self
        tocAddBookmark.action = #selector(addBookmark)
        tocPage.addSubview(tocAddBookmark)
        tocMenu.isBordered = false
        tocMenu.contentTintColor = .labelColor
        tocMenu.menu?.delegate = tocMenuFeeder
        tocMenu.menu?.autoenablesItems = false
        tocPage.addSubview(tocMenu)
        tocPage.addSubview(toc)
        tocPage.addSubview(noteToc)
        noteToc.isHidden = true
        noteToc.onSelect = { [weak self] ordinal in
            guard let self, let ref = self.tabs.tab.noteRef else { return }
            MarkdownDocView.editors(showing: ref, in: self.workspace).first?.revealHeading(ordinal: ordinal)
        }
        toc.onSelect = { [weak self] e in
            guard let self, let page = e.pageIndex else { return }
            self.session.jump(page: page, frac: e.frac, kind: .toc, label: e.label)
        }
        toc.onSelectBookmark = { [weak self] b in self?.session.jump(page: b.page, frac: b.frac, kind: .toc, label: b.title) }
        toc.onRenameBookmark = { [weak self] b in self?.session.beginBookmarkRename(b) }
        toc.onDeleteBookmark = { [weak self] b in self?.session.deleteBookmark(id: b.id) }
        toc.onEditCustom = { [weak self] id in
            guard let self else { return }
            TOCReviewActions.editTOCEntry(self.session, self.workspace, id: id, window: self.view.window)
        }
        toc.onShiftCustom = { [weak self] id, d in
            guard let self else { return }
            TOCReviewActions.shiftTOCEntry(self.session, self.workspace, id: id, delta: d, window: self.view.window)
        }
        toc.onDeleteCustom = { [weak self] id in
            guard let self else { return }
            TOCReviewActions.deleteTOCEntry(self.session, self.workspace, id: id, window: self.view.window)
        }
        thumbs.onSelect = { [weak self] p in self?.session.jump(page: p, frac: 0, kind: .list) }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let b = view.bounds
        let top = view.safeAreaInsets.top
        tabControl.frame = NSRect(x: 12, y: top + 10, width: b.width - 24, height: 28)
        var y = tabControl.frame.maxY + 8
        if !sectionControl.isHidden {
            sectionControl.frame = NSRect(x: 12, y: y, width: b.width - 24, height: 24)
            y = sectionControl.frame.maxY + 6
        }
        pageHost.frame = NSRect(x: 0, y: y, width: b.width, height: max(0, b.height - y))
        for v in [listScroll, thumbs, tocPage, agentPage] as [NSView] { v.frame = pageHost.bounds }
        for v in agentPage.subviews { v.frame = agentPage.bounds }
        let bs = tocAddBookmark.fittingSize
        tocAddBookmark.frame = NSRect(x: tocPage.bounds.width - 12 - bs.width, y: 0, width: bs.width, height: bs.height)
        let ms = tocMenu.fittingSize
        tocMenu.frame = NSRect(x: 8, y: (bs.height - ms.height) / 2, width: min(ms.width, max(0, tocAddBookmark.frame.minX - 16)),
                               height: ms.height)
        noteToc.frame = tocPage.bounds
        toc.frame = NSRect(x: 0, y: bs.height + 6, width: tocPage.bounds.width, height: max(0, tocPage.bounds.height - bs.height - 6))
        emptyLabel.frame = NSRect(x: 20, y: b.height / 2 - 30, width: b.width - 40, height: 60)
        // 窗口变高 / 列表刚建完第一批：可视区还空着就接着建（滚动那一路走 `boundsDidChange`）
        loadMoreIfNeeded()
    }

    // MARK: 订阅

    private func installObservers() {
        // 滚动到离底不足一屏就再建一批条目
        NotificationCenter.default.publisher(for: NSView.boundsDidChangeNotification, object: listScroll.contentView)
            .sink { [weak self] _ in self?.loadMoreIfNeeded() }
            .store(in: &bag)
        bindSession()
        tabs.tab.objectWillChange   // 标签换内容（笔记大纲、习题等页签看它）；会话的变化在 `bindSession`
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.queueRefresh() }
            .store(in: &bag)
        workspace.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.todayDirty = true; self?.queueRefresh() }
            .store(in: &bag)
        // 索引里笔记 / 批注的链接变了（别处建好了、批注存了）：关联页重取（内容没变不重建，不会闪）
        NotificationCenter.default.publisher(for: .searchIndexLinksChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] n in
                guard let self, let id = n.userInfo?["workspace"] as? String, id == SearchSources.indexID(self.workspace) else { return }
                self.linksMayHaveChanged()
            }
            .store(in: &bag)
        // 笔记存了（本窗口打字的自动保存，或别处 / Agent 改的）：关联页的链出 / 反向链接可能变了
        workspace.events
            .filter { if case .noteSavedInApp = $0 { return true } else { return false } }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.linksMayHaveChanged()
                if self?.tab == .contents { self?.queueRefresh() }   // 笔记目录跟着正文走
            }
            .store(in: &bag)
        // 记了一次作答 / 判了对错（`exercisesChanged`）：关联页里习题前的「做没做、对不对」跟着变
        workspace.events
            .filter { $0 == .exerciseAttemptRecorded || $0 == .exercisesChanged }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.linksMayHaveChanged() }
            .store(in: &bag)
        // 回顾点变了（任何文档）：整个工作区那份作废，回顾分区重读
        workspace.events
            .filter { if case .reviewMarksChanged = $0 { return true } else { return false } }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.allReviewsCache = nil
                if self.tab == .notes, self.notesSection == .review { self.queueRefresh() }
            }
            .store(in: &bag)
        // 日程变了（打勾 / 加 / Agent 排计划 / 同步拉来）：「今天」页重读（内容没变不重建）
        workspace.events
            .filter { $0 == .scheduleChanged }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.todayDirty = true
                if self.tab == .today { self.queueRefresh() }
            }
            .store(in: &bag)
        NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.todayDirty = true
                if self.tab == .today { self.queueRefresh() }
            }
            .store(in: &bag)
        // 设置里开 / 关 Agent：分段加 / 减最后那段；关掉时对话已被模型结束，视图一并丢掉
        AgentPanelModel.shared.$enabled
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                if !AgentPanelModel.shared.enabled { self.dropAgentView() }
                self.rebuildTabControl()
            }
            .store(in: &bag)
    }

    /// 顶部分段按当前可用的页重建（只在页的组成变了时动）；当前页没了就回「信息」。
    private func rebuildTabControl() {
        var defs: [(InspectorTab, String, String)] = [
            (.info, "info.circle", L("Info")), (.thumbnails, "rectangle.grid.1x2", L("Thumbnails")),
            (.contents, "list.bullet.indent", L("Contents")), (.notes, "note.text", L("Notes")),
            (.links, "link", L("Links")), (.today, "checklist", L("Today")),
        ]
        if AgentPanelModel.shared.enabled { defs.append((.agent, "sparkles", L("Agent"))) }
        let list = defs.map(\.0)
        guard list != tabList else { return }
        tabList = list
        tabControl.segmentCount = defs.count
        for (i, d) in defs.enumerated() {
            tabControl.setImage(NSImage(systemSymbolName: d.1, accessibilityDescription: d.2), forSegment: i)
            tabControl.setToolTip(d.2, forSegment: i)
        }
        if !list.contains(tab) {
            show(tab: .info)
        } else {
            tabControl.selectedSegment = list.firstIndex(of: tab) ?? 0
        }
    }

    /// 切到某一页（Agent 开关 / 框选截图投给 Agent 从外面调）。
    func show(tab t: InspectorTab) {
        // 页签列表是异步订阅在下一拍建的：刚建好的 Inspector（后台标签第一次显示、`ReaderWindowController.adoptChrome` 来调）此刻还空着，当场建
        if tabList.isEmpty { rebuildTabControl() }
        guard tabList.contains(t) else { return }
        tabControl.selectedSegment = tabList.firstIndex(of: t) ?? 0
        guard t != tab else { return }
        tab = t
        applyTab()
        onTabChange()
    }

    /// 本窗口的会话（建好就不换）：订一次。
    private func bindSession() {
        let s = session
        s.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.queueRefresh() }
            .store(in: &bag)
        // 笔迹按页汇总：每写一笔 `inkRev` 都变，歇 0.3s 再查（连着写字时前面的请求作废）。
        // 只在笔迹分区看得见时查：这条是整篇 `json_extract` 汇总，和主线程共用一把库锁，别的页签开着时白查还挡写库
        s.$strokes
            .dropFirst()
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.inkSummariesStale = true; self?.loadInkSummariesIfShown() }
            .store(in: &bag)
        inkSummariesStale = true
        inkSummaries = []
    }

    func queueRefresh() {
        guard isShowing else { refreshDeferred = true; return }
        refresher.request()
    }

    /// 看得见：在窗口里、是它那组里正显示着的标签、Inspector 没收起。
    /// 看不见时会话 / 工作区一有变化就重建是白干（2026-12-05：收起的、后台标签里的 Inspector 照样每翻一页重建信息页、
    /// 「今天」页每次查三遍库），只记一笔，露面时补（`prepareToShow` / 展开 / `viewWillAppear`）。
    private var isShowing: Bool {
        guard let win = view.window, win.isSelectedTab else { return false }
        if let split = parent as? NSSplitViewController, split.splitViewItem(for: self)?.isCollapsed == true { return false }
        return true
    }

    /// 露面了：攒下的刷新补一次。
    func flushIfShowing() {
        guard refreshDeferred, isShowing else { return }
        refreshDeferred = false
        refresh()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        flushIfShowing()
    }

    // MARK: 切页

    @objc private func tabChanged() {
        tab = tabList[max(0, min(tabControl.selectedSegment, tabList.count - 1))]
        applyTab()
        onTabChange()
    }

    @objc private func sectionChanged() {
        notesSection = sections[max(0, sectionControl.selectedSegment)]
        lastSignature = ""
        resetPaging()
        refresh()
    }

    @objc func addBookmark() { session.beginBookmarkAtCurrent() }

    /// 目录页下拉的内容（每次打开现建：勾选态、可用态跟着当前文档走）。第一项是下拉按钮自己的标题。
    private func fillTOCMenu(_ m: NSMenu) {
        let s = session
        let head = m.items.first
        m.removeAllItems()
        if let head { m.addItem(head) }
        let showCustom = ClosureMenuItem(L("Show Custom Contents")) { s.tocShowsPDF = false }
        showCustom.state = s.tocIsCustom ? .on : .off
        showCustom.isEnabled = !s.customTOC.isEmpty
        let showPDF = ClosureMenuItem(L("Show PDF Contents")) { s.tocShowsPDF = true }
        showPDF.state = s.tocIsCustom ? .off : .on
        showPDF.isEnabled = !s.customTOC.isEmpty
        m.addItem(showCustom)
        m.addItem(showPDF)
        m.addItem(.separator())
        let add = ClosureMenuItem(L("Add Contents Entry at Current Position…")) { [weak self] in
            guard let self else { return }
            let mark = s.currentMark
            TOCReviewActions.addTOCEntry(s, self.workspace, page: mark.page, frac: mark.frac, window: self.view.window)
        }
        add.isEnabled = s.documentId != nil
        m.addItem(add)
        let copy = ClosureMenuItem(L("Copy PDF Contents to Edit")) { [weak self] in
            guard let self else { return }
            TOCReviewActions.copyPDFTOC(s, self.workspace, window: self.view.window)
        }
        copy.isEnabled = !s.pdfTOC.isEmpty
        m.addItem(copy)
        let clear = ClosureMenuItem(L("Clear Custom Contents…")) { [weak self] in
            guard let self else { return }
            TOCReviewActions.clearCustomTOC(s, self.workspace, window: self.view.window)
        }
        clear.isEnabled = !s.customTOC.isEmpty
        m.addItem(clear)
    }

    private func applyTab() {
        linksShown = 0   // 列表被别的页占过：回到关联页必须重建
        todayShown = ""  // 同上：回到「今天」页必须重建
        todayDirty = true
        sectionControl.isHidden = tab != .notes
        sectionControl.selectedSegment = sections.firstIndex(of: notesSection) ?? 0
        lastSignature = ""
        resetPaging()
        view.needsLayout = true
        refresh()
    }

    // MARK: 刷新

    func refresh() {
        Probe.hit(.inspectorRefresh)   // Inspector 刷新一次（自测：收起 / 后台时不该来）
        let s = session
        thumbs.isHidden = tab != .thumbnails
        tocPage.isHidden = tab != .contents
        agentPage.isHidden = tab != .agent
        let needsDoc = tab == .info || tab == .notes
        let doc = documentId.flatMap { workspace.document(id: $0) }
        listScroll.isHidden = !(needsDoc && doc != nil) && tab != .links && tab != .today
        emptyLabel.isHidden = !(needsDoc && doc == nil)
        if needsDoc && doc == nil {
            emptyLabel.stringValue = "\(L("No Document"))\n\(L("Select a document to see its info and notes."))"
        }
        switch tab {
        case .agent:
            ensureAgentContent()
        case .thumbnails:
            thumbs.update(pdf: s.pdf, docKey: s.displayKey, align: s.scanAlign, currentPage: s.currentPageIndex,
                          layoutHeights: s.cachedLayout?.heights)
        case .contents:
            if let ref = tabs.tab.noteRef {
                // Markdown 笔记：目录 = 正文里的 `#` 标题（编辑区的实时正文，没开着就读文件）
                toc.isHidden = true; tocAddBookmark.isHidden = true; tocMenu.isHidden = true; noteToc.isHidden = false
                noteToc.update(text: MarkdownDocView.editors(showing: ref, in: workspace).first?.currentText
                               ?? workspace.noteBody(ref) ?? "")
                return
            }
            toc.isHidden = false; tocAddBookmark.isHidden = false; tocMenu.isHidden = false; noteToc.isHidden = true
            tocAddBookmark.isEnabled = s.documentId != nil
            tocMenu.isEnabled = s.documentId != nil
            let menuTitle = s.tocIsCustom ? L("Custom Contents") : L("PDF Contents")
            if tocMenu.title != menuTitle || tocMenu.numberOfItems == 0 {
                tocMenu.menu?.removeAllItems()
                let head = NSMenuItem(title: menuTitle, action: nil, keyEquivalent: "")
                head.image = NSImage(systemSymbolName: s.tocIsCustom ? "list.bullet.indent" : "doc.text", accessibilityDescription: nil)
                tocMenu.menu?.addItem(head)
                view.needsLayout = true
            }
            toc.customIDs = s.tocIsCustom ? Set(s.customTOC.map(\.id)) : []
            toc.update(entries: s.toc, bookmarks: s.bookmarks, currentPage: s.currentPageIndex)
        case .info:
            guard let doc else { return }
            if locationsDoc != doc.id { reloadLocations(doc.id) }
            // 签名不含页码：翻页只改「进度」那一格的文字（原来每翻一页整列拆掉重建）
            let sig = "info|\(doc.id)|\(doc.title)|\(doc.pageCount)|\(locations.map { "\($0.id)\($0.isValid)" })"
            guard sig != lastSignature else {
                let text = progressText(doc)
                if let v = progressValue, v.stringValue != text { v.stringValue = text }
                return
            }
            lastSignature = sig
            rebuild(infoRows(doc))
        case .notes:
            guard doc != nil else { return }
            loadInkSummariesIfShown()
            let sig = notesSignature()
            guard sig != lastSignature else { return }
            lastSignature = sig
            rebuild(notesRows())
        case .links:
            refreshLinks()
        case .today:
            // 会话变化（翻页、平板写字）也会走到这里：日程没变就不查库
            guard todayDirty else { return }
            refreshToday()
        }
    }

    /// 上一次上屏的「今天」内容签名（一样就不重建：别处每改一次日程都会通知，列表别跟着闪，输入框也别丢焦点）。
    var todayShown = ""
    /// 「今天」页的输入框（加完一件把光标放回去，连着加）。
    weak var todayAddField: NSTextField?
    /// 关联页的数据要异步取（先对一遍笔记与批注的索引），按「看的是什么」的签名去重；取回来时签名还对才上屏。
    var linksToken = 0
    /// 上一次上屏的关联内容（一样就不重建：自动保存每 0.8 秒一次，列表别跟着闪）。
    var linksShown = 0
    // MARK: 列表分页

    /// 重建列表：头部（标题 / 筛选器这些，条数固定）当场建，条目**一条都不当场建**。
    /// 🔴 切页那一拍里一条都别建：实测一张卡片 ≈0.6ms 构造 + 0.8ms 布局 + 1ms 绘制，
    /// 首屏 30 条就是 70ms 上下，切到「笔记」页会明显顿一下（用户 2026-09-20 报）。
    /// 所以切过去先把页面切开、列表留空，条目按拍补（`scheduleBatch`），每拍只建一小批。
    func rebuild(_ rows: InspectorRows) {
        Probe.hit(.inspectorRebuild)   // 列表整个拆掉重建一次
        for v in listStack.arrangedSubviews { listStack.removeArrangedSubview(v); v.removeFromSuperview() }
        for v in rows.head { addRow(v) }
        pendingItems = rows.items
        // 重建前已经建出多少条，就补回多少条：删一条 / 改一条笔记会重建整张列表，
        // 要是退回第一批，用户滚到的位置就没了。这一段同样按拍补，不在一拍里补几百条。
        restoreTarget = min(loadedItems, rows.items.count)
        loadedItems = 0
        loadMoreIfNeeded()
    }

    func rebuild(_ views: [NSView]) { rebuild(InspectorRows(head: views)) }

    private func addRow(_ v: NSView) {
        listStack.addArrangedSubview(v)
        v.widthAnchor.constraint(equalTo: listStack.widthAnchor, constant: -32).isActive = true
    }

    /// 建下一批条目。
    private func appendBatch() {
        guard !pendingItems.isEmpty else { return }
        let n = min(Self.batchSize, pendingItems.count)
        for make in pendingItems.prefix(n) { addRow(make()) }
        pendingItems.removeFirst(n)
        loadedItems += n
    }

    /// 还该不该接着建：补回重建前的条数，或者内容还没盖过「可视区再往下一屏」。
    private func needsMoreItems() -> Bool {
        guard !pendingItems.isEmpty else { return false }
        if loadedItems < restoreTarget { return true }
        let clip = listScroll.contentView.bounds
        guard clip.height > 0, !listScroll.isHidden else { return false }
        return listStack.frame.height - clip.maxY < clip.height
    }

    /// 要建就排到下一拍建（切页 / 滚动 / 布局都走这里）。每拍只建一小批，建完接着排下一拍，
    /// 直到填满可视区——这样主线程每拍只占十几毫秒，切页和滚动都不会被卡住。
    private func loadMoreIfNeeded() {
        guard !batchScheduled, needsMoreItems() else { return }
        batchScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.batchScheduled = false
            self.appendBatch()
            self.listStack.layoutSubtreeIfNeeded()   // 量到新高度，下一拍才知道还差多少
            self.loadMoreIfNeeded()
        }
    }

    /// 把一串数据包成「怎么建」的闭包。🔴 `self` 一律弱捕获——这些闭包由 `self` 存着（`pendingItems`），
    /// 强捕获就是一个环，列表没滚完的窗口关掉后整个 Inspector 都不释放。
    func lazyItems<T>(_ list: [T], _ make: @escaping (InspectorViewController, T) -> NSView) -> [() -> NSView] {
        list.map { e in { [weak self] in self.map { make($0, e) } ?? NSView() } }
    }

    /// 换了页 / 换了分区 / 换了文档：列表是另一份了，从第一批重来并回到顶部。
    func resetPaging() {
        loadedItems = 0
        restoreTarget = 0
        pendingItems = []
        listScroll.contentView.scroll(to: .zero)
        listScroll.reflectScrolledClipView(listScroll.contentView)
    }

    func reloadLocations(_ id: String) {
        locationsDoc = id
        variants = workspace.variants(documentId: id)
        locations = workspace.locations(documentId: id)
    }

    /// 笔迹分区正显示着、汇总又过时了才查。
    private func loadInkSummariesIfShown() {
        guard inkSummariesStale, isShowing, tab == .notes, notesSection == .ink else { return }
        loadInkSummaries()
    }

    private func loadInkSummaries() {
        Probe.hit(.inspectorInkSummary)   // 笔迹按页汇总查一次库
        inkSummariesStale = false
        inkLoadToken += 1
        let token = inkLoadToken
        let store = session.store, doc = documentId
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let loaded = InkPageSummary.load(store: store, documentId: doc)
            DispatchQueue.main.async {
                guard let self, token == self.inkLoadToken else { return }
                self.inkSummaries = loaded
                if self.tab == .notes, self.notesSection == .ink { self.lastSignature = ""; self.refresh() }
            }
        }
    }

}

#if DEBUG
// MARK: - 自测用的访问口（`Sources/SelfTest/`，只在 Debug 包里有）
extension InspectorViewController {
    /// 信息页「进度」那一格此刻的文字。
    var selfTestProgressText: String? { progressValue?.stringValue }
}
#endif
