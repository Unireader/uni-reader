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
    var currentTab: InspectorTab { tab }

    private let tabControl = NSSegmentedControl()
    private let sectionControl = NSSegmentedControl()
    private let pageHost = NSView()
    private let listScroll = NSScrollView()
    private let listStack = FlippedStackView()
    private let thumbs = ThumbnailListNSView()
    private let toc = TOCOutlineView()
    private let noteToc = NoteOutlineView()
    private let tocAddBookmark = NSButton()
    /// 目录页左下角的下拉：显示自建 / PDF 目录、加目录项、从 PDF 目录复制、清空（`TOC-REVIEW-PLAN.md §2.3`）。
    private let tocMenu = NSPopUpButton(frame: .zero, pullsDown: true)
    private lazy var tocMenuFeeder = MenuFeeder { [weak self] m in self?.fillTOCMenu(m) }
    private let tocPage = NSView()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")
    private let agentPage = NSView()
    private var agentView: AgentChatsView?
    private let agentPlaceholder = PlaceholderView()

    private var tab: InspectorTab = .info
    /// 顶部分段此刻有哪几页（Agent 关掉时没有最后那段）。
    private var tabList: [InspectorTab] = []
    private var bag = Set<AnyCancellable>()
    private var sessionBag = Set<AnyCancellable>()
    private weak var boundSession: DocSession?
    private var refreshQueued = false
    /// 看不见时（收起 / 不是最前面的标签 / 还没进窗口）攒下的刷新，露面时补（`flushIfShowing`）。
    private var refreshDeferred = false
    /// 「今天」页要重读日程（只看日程通知 / 工作区变化 / 切到这一页；会话的变化与它无关，翻页写字都不该查库）。
    private var todayDirty = true
    /// 笔迹按页汇总过时了（写了笔、换了文档），下次笔迹分区露面时再查。
    private var inkSummariesStale = true
    /// 信息页「进度」那一格：翻页只改它的文字，不整列重建。
    private weak var progressValue: NSTextField?
    private var lastSignature = ""
    private var inkSummaries: [InkPageSummary] = []
    private var inkLoadToken = 0
    private var inkExpanded = true
    private var variants: [LibVariant] = []
    private var locations: [LibLocation] = []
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
    private static var reviewFilter = ReviewFilter()
    /// 整个工作区的回顾点（只在「整个工作区」范围时读；收到 `reviewMarksDidChange` 作废）。
    private var allReviewsCache: [ReviewMark]?

    private static let sectionKey = "inspectorNotesSection"
    private var notesSection: NotesSection {
        get {
            let s = NotesSection(rawValue: UserDefaults.standard.string(forKey: Self.sectionKey) ?? "") ?? .text
            return sections.contains(s) ? s : .text
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: Self.sectionKey) }
    }
    /// 二级分区：网页 AI 停用期间没有「AI 对话」（`AIPanelModel.available`）。
    private let sections = NotesSection.allCases.filter { $0 != .ai || AIPanelModel.available }

    init(tabs: TabsModel, workspace: WorkspaceManager) {
        self.tabs = tabs
        self.workspace = workspace
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    private var session: DocSession { tabs.tab.session }
    private var documentId: String? { tabs.tab.docID }

    // MARK: 视图

    override func loadView() {
        let root = FlippedView()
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

        emptyLabel.alignment = .center
        emptyLabel.textColor = .labelColor
        for v in [tabControl, sectionControl, pageHost, emptyLabel] as [NSView] { root.addSubview(v) }
        for v in [listScroll, thumbs, tocPage, agentPage] as [NSView] { pageHost.addSubview(v) }
        agentPlaceholder.set(symbol: "folder", title: L("No Workspace"), detail: L("Open a workspace to talk to the agent about it."))
        view = root
        installObservers()
        applyTab()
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
        tabs.objectWillChange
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
        NotificationCenter.default.publisher(for: .markdownNoteSavedInApp, object: workspace)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.linksMayHaveChanged()
                if self?.tab == .contents { self?.queueRefresh() }   // 笔记目录跟着正文走
            }
            .store(in: &bag)
        // 回顾点变了（任何文档）：整个工作区那份作废，回顾分区重读
        NotificationCenter.default.publisher(for: .reviewMarksDidChange, object: workspace)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.allReviewsCache = nil
                if self.tab == .notes, self.notesSection == .review { self.queueRefresh() }
            }
            .store(in: &bag)
        // 日程变了（打勾 / 加 / Agent 排计划 / 同步拉来）：「今天」页重读（内容没变不重建）
        NotificationCenter.default.publisher(for: .scheduleDidChange, object: workspace)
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

    private func bindSession() {
        let s = session
        guard boundSession !== s else { return }
        boundSession = s
        sessionBag.removeAll()
        lastSignature = ""
        resetPaging()   // 换了文档 = 换了一份列表
        s.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.queueRefresh() }
            .store(in: &sessionBag)
        // 笔迹按页汇总：每写一笔 `inkRev` 都变，歇 0.3s 再查（连着写字时前面的请求作废）。
        // 只在笔迹分区看得见时查：这条是整篇 `json_extract` 汇总，和主线程共用一把库锁，别的页签开着时白查还挡写库
        s.$strokes
            .dropFirst()
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.inkSummariesStale = true; self?.loadInkSummariesIfShown() }
            .store(in: &sessionBag)
        inkSummariesStale = true
        inkSummaries = []
    }

    private func queueRefresh() {
        guard isShowing else { refreshDeferred = true; return }
        guard !refreshQueued else { return }
        refreshQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refreshQueued = false
            guard self.isShowing else { self.refreshDeferred = true; return }
            self.refresh()
        }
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

    @objc private func addBookmark() { session.beginBookmarkAtCurrent() }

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

    private func refresh() {
        Probe.hit("inspector.refresh")   // Inspector 刷新一次（自测：收起 / 后台时不该来）
        bindSession()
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

    // MARK: 「今天」页（`SCHEDULE-PLAN.md §4.4`）

    /// 上一次上屏的「今天」内容签名（一样就不重建：别处每改一次日程都会通知，列表别跟着闪，输入框也别丢焦点）。
    private var todayShown = ""
    /// 「今天」页的输入框（加完一件把光标放回去，连着加）。
    private weak var todayAddField: NSTextField?

    private func refreshToday() {
        Probe.hit("inspector.today")   // 「今天」页重读日程一次（要查三遍库）
        todayDirty = false
        guard workspace.store != nil else {
            todayShown = ""
            rebuild([hint(L("Open a workspace to see its schedule."))])
            return
        }
        let today = ScheduleDay.today()
        let items = workspace.scheduleItems(from: today, to: today)
        let overdue = workspace.overdueScheduleItems(before: today)
        let plans = Dictionary(workspace.schedulePlans.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        let sig = ([today] + (items + overdue).map { "\($0.id)|\($0.title)|\($0.isDone)|\($0.startMin)|\($0.day)|\($0.durationMin)|\(plans[$0.planId] ?? "")" })
            .joined(separator: "\n")
        guard sig != todayShown else { return }
        let refocus = todayAddField.map { f in view.window?.firstResponder === f.currentEditor() } ?? false
        todayShown = sig
        var rows: [NSView] = []
        let open = ClosureButton { [weak self] in self?.tabs.openSchedule(focus: ScheduleFocus(day: today, itemId: nil)) }
        open.title = L("Open Schedule")
        open.bezelStyle = .push
        open.controlSize = .small
        let title = sectionTitle(ScheduleFormat.day(today, today: today))
        let done = items.filter(\.isDone).count
        let count = label(items.isEmpty ? "" : String(format: L("Done %d of %d"), done, items.count), .caption1)
        count.textColor = .labelColor
        rows.append(hstack([vstack([title, count], spacing: 2), flexible(), open]))
        let field = NSTextField()
        field.placeholderString = L("Add for today, press Return")
        field.target = self
        field.action = #selector(addTodayItem(_:))
        todayAddField = field
        rows.append(field)
        if items.isEmpty {
            rows.append(hint(L("Nothing planned for today.")))
        } else {
            rows += items.map { todayCard($0, planTitle: plans[$0.planId], today: today) }
        }
        if !overdue.isEmpty {
            rows.append(spacer(4))
            let moveAll = ClosureButton { [weak self] in
                self?.report { try self?.workspace.moveScheduleItems(ids: overdue.map(\.id), to: today) }
            }
            moveAll.title = L("Move All to Today")
            moveAll.bezelStyle = .push
            moveAll.controlSize = .small
            rows.append(hstack([sectionTitle(String(format: L("Overdue (%d)"), overdue.count)), flexible(), moveAll]))
            rows += overdue.map { todayCard($0, planTitle: plans[$0.planId], today: today) }
        }
        rebuild(rows)
        if refocus { view.window?.makeFirstResponder(field) }
    }

    /// 一件事：勾选框（打勾 = 做完）+ 标题 + 小字（哪天 · 几点 · 计划）；点它 = 到日程里看这一件。
    private func todayCard(_ m: LibScheduleItem, planTitle: String?, today: String) -> NSView {
        let check = ClosureButton { [weak self] in self?.report { try self?.workspace.setScheduleDone(ids: [m.id], done: !m.isDone) } }
        check.setButtonType(.switch)
        check.title = ""
        check.state = m.isDone ? .on : .off
        check.toolTip = m.isDone ? L("Mark as Not Done") : L("Mark as Done")
        var attrs: [NSAttributedString.Key: Any] = [.font: NSFont.preferredFont(forTextStyle: .body), .foregroundColor: NSColor.labelColor]
        if m.isDone { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        let t = multiline(m.title, .body, lines: 2)
        t.attributedStringValue = NSAttributedString(string: m.title, attributes: attrs)
        var col: [NSView] = [t]
        let subText = ScheduleFormat.subtitle(m, planTitle: planTitle, showDay: m.day != today, today: today)
        if !subText.isEmpty {
            let sub = label(subText, .caption1)
            sub.textColor = .labelColor
            col.append(sub)
        }
        let content = hstack([check, vstack(col, spacing: 2)], alignment: .top, spacing: 4)
        let card = InspectorCard(content: content, buttons: [])
        card.onTap = { [weak self] in self?.tabs.openSchedule(focus: ScheduleFocus(day: m.day.isEmpty ? nil : m.day, itemId: m.id)) }
        card.toolTip = m.detail.isEmpty ? nil : String(m.detail.prefix(400))
        card.menuProvider = { [weak self] in
            guard let self else { return nil }
            let menu = NSMenu()
            menu.addItem(ClosureMenuItem(m.isDone ? L("Mark as Not Done") : L("Mark as Done")) { [weak self] in
                self?.report { try self?.workspace.setScheduleDone(ids: [m.id], done: !m.isDone) }
            })
            if let tomorrow = ScheduleDay.adding(1, to: today) {
                menu.addItem(ClosureMenuItem(L("Move to Tomorrow")) { [weak self] in
                    self?.report { try self?.workspace.moveScheduleItems(ids: [m.id], to: tomorrow) }
                })
            }
            if m.day != today {
                menu.addItem(ClosureMenuItem(L("Move to Today")) { [weak self] in
                    self?.report { try self?.workspace.moveScheduleItems(ids: [m.id], to: today) }
                })
            }
            menu.addItem(.separator())
            menu.addItem(ClosureMenuItem(L("Show in Schedule")) { [weak self] in
                self?.tabs.openSchedule(focus: ScheduleFocus(day: m.day.isEmpty ? nil : m.day, itemId: m.id))
            })
            return menu
        }
        return card
    }

    @objc private func addTodayItem(_ sender: NSTextField) {
        let t = sender.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        do {
            try workspace.addScheduleItems([.init(title: t, day: ScheduleDay.today())], planId: "", agent: "")
            sender.stringValue = ""
        } catch {
            Alerts.report(error, in: view.window)
        }
    }

    /// 写库没做成：在这扇窗口上说原因（清理方案 P0-7）。
    private func report(_ body: () throws -> Void) {
        do { try body() } catch { Alerts.report(error, in: view.window) }
    }

    // MARK: 关联页（`KNOWLEDGE-LINKS-PLAN.md §5`）

    /// 关联页的数据要异步取（先对一遍笔记与批注的索引），按「看的是什么」的签名去重；取回来时签名还对才上屏。
    private var linksToken = 0
    /// 上一次上屏的关联内容（一样就不重建：自动保存每 0.8 秒一次，列表别跟着闪）。
    private var linksShown = 0

    /// 正在看什么：一篇笔记（链出用编辑器里的实时正文），或某本书的某一页（链出用这一页批注的实时正文）。
    private func linksSignature() -> String? {
        if let ref = tabs.tab.noteRef {
            let text = MarkdownDocView.editors(showing: ref, in: workspace).first?.currentText ?? ""
            return "md|\(ref.key)|\(text.hashValue)"
        }
        guard let d = documentId else { return nil }
        let p = session.currentPageIndex
        // 整本书的批注都算（关联页也列别的页上批注链出去的）
        var h = Hasher()
        for n in session.textNotes { h.combine(n.id); h.combine(n.page); h.combine(n.text) }
        for n in session.imageNotes { h.combine(n.id); h.combine(n.page); h.combine(n.caption) }
        return "pdf|\(d)|\(p)|\(h.finalize())"
    }

    private func refreshLinks() {
        guard let sig = linksSignature() else {
            guard lastSignature != "links|none" else { return }
            lastSignature = "links|none"
            linksShown = 0
            rebuild([hint(L("Open a document or a Markdown note to see its links."))])
            return
        }
        guard "links|" + sig != lastSignature else { return }
        lastSignature = "links|" + sig
        linksToken += 1
        let token = linksToken
        Task { [weak self] in
            // 翻页、打字时停手 0.25 秒再取，别每一下都对一遍索引
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard let self, token == self.linksToken else { return }
            let all = await KnowledgeGraph.load(self.workspace, wait: 3)
            guard token == self.linksToken, self.tab == .links else { return }
            let (views, content) = self.linksRows(all)
            guard content != self.linksShown || self.listStack.arrangedSubviews.isEmpty else { return }
            self.linksShown = content
            self.rebuild(views)
        }
    }

    /// 笔记 / 书页改过、别处存了笔记：关联页按签名重取（签名本身不含别处的改动，清掉它强制重取）。
    func linksMayHaveChanged() {
        guard tab == .links else { return }
        lastSignature = ""
        queueRefresh()
    }

    /// 返回行与「内容指纹」（指纹一样 = 显示的东西没变）。
    private func linksRows(_ all: [KnowledgeGraph.Link]) -> ([NSView], Int) {
        let ctx = KnowledgeGraph.context(workspace)
        var views: [NSView] = []
        var h = Hasher()
        func section(_ title: String, _ links: [KnowledgeGraph.Link], outgoing: Bool, showPage: Bool = false) {
            guard !links.isEmpty else { return }
            h.combine(title)
            views.append(sectionTitle("\(title) · \(links.count)"))
            for l in links { h.combine(l); views.append(linkCard(l, outgoing: outgoing, showPage: showPage)) }
        }
        if let ref = tabs.tab.noteRef {
            h.combine(ref)
            views.append(label(String(format: L("Links of “%@”"), ref.title), .headline))
            let text = MarkdownDocView.editors(showing: ref, in: workspace).first?.currentText ?? workspace.noteBody(ref) ?? ""
            section(L("Links in this note"), KnowledgeGraph.outgoing(text: text, from: .note(ref), ctx), outgoing: true)
            section(L("Backlinks"), KnowledgeGraph.backlinks(all, note: ref), outgoing: false)
        } else if let d = documentId {
            let s = session, p = s.currentPageIndex
            h.combine(d); h.combine(p)
            views.append(label(String(format: L("Links on page %d"), p + 1), .headline))
            // 这本书全部批注链出去的（实时）；这一页的单列一组，其余页的另一组（停在别的页也看得到，用户 2026-11-12 报）
            var out: [KnowledgeGraph.Link] = []
            for n in s.textNotes {
                out += KnowledgeGraph.outgoing(text: n.text, from: .annotation(documentId: d, id: n.id.uuidString, page: n.page), line: 1, ctx)
            }
            for n in s.imageNotes {
                out += KnowledgeGraph.outgoing(text: n.caption, from: .annotation(documentId: d, id: n.id.uuidString, page: n.page), line: 1, ctx)
            }
            func onPage(_ l: KnowledgeGraph.Link) -> Bool { if case .annotation(_, _, p) = l.from { return true }; return false }
            var ids = Set(s.textNotes.filter { $0.page == p }.map { $0.id.uuidString })
            ids.formUnion(s.highlights.filter { $0.page == p }.map { $0.id.uuidString })
            ids.formUnion(s.imageNotes.filter { $0.page == p }.map { $0.id.uuidString })
            ids.formUnion(s.bookmarks.filter { $0.page == p }.map { $0.id.uuidString })
            section(L("Linked from annotations on this page"), out.filter(onPage), outgoing: true)
            let toThisPage = KnowledgeGraph.toPage(all, documentId: d, page: p, annotationIDs: ids)
                .filter { if case .annotation(d, _, p) = $0.from { return false }; return true }
            section(L("Links to this page"), toThisPage, outgoing: false)
            // 链到这本书（整本、别的页、别的批注）的，本书自己批注里的不算（那些在「其他页的批注链到」里）
            let here = Set(toThisPage)
            let toBook = all.filter { $0.to?.documentID == d && !here.contains($0) && $0.from.documentID != d }
            section(L("Links to this book"), toBook, outgoing: false, showPage: true)
            section(L("Linked from annotations on other pages"), out.filter { !onPage($0) }, outgoing: true, showPage: true)
        }
        if views.count <= 1 {
            views.append(hint(L("Nothing is linked here yet. In a note or an annotation, type [[ to link a note, a book page or an annotation.")))
        }
        return (views, h.finalize())
    }

    /// 一行：链出的显示「指到哪」，被引用的显示「从哪来」；点了打开它。第二行是链接所在那一行的文字。
    /// `showPage` = 第二行前面注明「哪一页」：链出的注明批注在第几页，被引用的注明链到第几页（整本书的不注）。
    private func linkCard(_ l: KnowledgeGraph.Link, outgoing: Bool, showPage: Bool = false) -> NSView {
        let shown = outgoing ? l.to : l.from
        let (symbol, title) = shown.map(describe) ?? ("link.badge.plus", String(format: L("Not found: %@"), l.raw))
        var detail = l.context
        if showPage {
            let pg: Int?
            switch outgoing ? l.from : (l.to ?? l.from) {
            case .annotation(_, let a, let p): pg = p ?? annotationPage(a)
            case .document(_, let p): pg = p
            case .note: pg = nil
            }
            if let pg { detail = String(format: L("Page %d"), pg + 1) + " · " + detail }
        }
        if !outgoing, case .note = l.from, let line = l.line { detail = String(format: L("Line %d"), line) + " · " + detail }
        let sub = multiline(detail, .caption1, lines: 2)
        sub.textColor = .labelColor
        let card = InspectorCard(content: vstack([symbolLabel(symbol, title), sub], spacing: 2), buttons: [])
        if let shown { card.onTap = { [weak self] in
            guard let self else { return }
            if case .note(let ref) = shown { self.tabs.openMarkdown(ref) } else { DeepLinkRouter.open(shown, in: self.workspace) }
        } }
        return card
    }

    private func describe(_ t: LinkTarget) -> (String, String) {
        switch t {
        case .note(let ref):
            return ("doc.text", workspace.note(ref: ref)?.title ?? ref.title)
        case .document(let d, let p):
            let title = workspace.document(id: d)?.title ?? d
            return ("book.closed", p.map { String(format: L("%@ · page %d"), title, $0 + 1) } ?? title)
        case .annotation(let d, let a, let p):
            let title = workspace.document(id: d)?.title ?? d
            var page = p
            if page == nil, d == documentId { page = annotationPage(a) }
            return ("note.text", L("Annotation") + " · " + (page.map { String(format: L("%@ · page %d"), title, $0 + 1) } ?? title))
        }
    }

    private func annotationPage(_ id: String) -> Int? {
        let s = session
        if let n = s.textNotes.first(where: { $0.id.uuidString == id }) { return n.page }
        if let h = s.highlights.first(where: { $0.id.uuidString == id }) { return h.page }
        if let n = s.imageNotes.first(where: { $0.id.uuidString == id }) { return n.page }
        return s.bookmarks.first(where: { $0.id.uuidString == id })?.page
    }

    // MARK: Agent 页

    /// 头一次切到 Agent 页才建对话视图（视图进窗口时才连 Agent，别让没打开过的窗口白拉起进程）；
    /// 换了工作区 → 模型给的是另一份对话，视图重建。
    private func ensureAgentContent() {
        guard AgentPanelModel.shared.enabled else { return }
        guard let folder = workspace.folder else {
            dropAgentView()
            setAgentContent(agentPlaceholder)
            return
        }
        let cwd = folder.deletingLastPathComponent()
        // 换了工作目录 → 模型里换成新的一批对话（旧的结束），外壳也重建
        AgentPanelModel.shared.chats(in: workspace, cwd: cwd)
        if agentView?.cwd != cwd {
            let v = AgentChatsView(workspace: workspace, cwd: cwd, workspaceName: workspace.name)
            agentView = v
            setAgentContent(v)
        } else if agentView?.workspaceName != workspace.name {
            agentView?.workspaceName = workspace.name
        }
    }

    /// 切到这个标签、窗口画出来之前（`ReaderWindowController.tabWillShow`）：Agent 对话把不在前面时攒下的补上。
    func prepareToShow() {
        agentView?.catchUp()
        flushIfShowing()
    }

    /// Agent 页开着时，对话记录滚到哪（切标签时抄给下一个标签，见 `ReaderWindowController.ChromeSnapshot`）。
    var agentScrollSpot: AgentChatsView.ScrollSpot? { tab == .agent ? agentView?.scrollSpot : nil }

    func adoptAgentScroll(_ spot: AgentChatsView.ScrollSpot) {
        guard tab == .agent else { return }
        agentView?.adoptScroll(spot)
    }

    private func setAgentContent(_ v: NSView) {
        guard v.superview !== agentPage else { return }
        for s in agentPage.subviews { s.removeFromSuperview() }
        v.frame = agentPage.bounds
        agentPage.addSubview(v)
    }

    private func dropAgentView() {
        agentView?.removeFromSuperview()
        agentView = nil
    }

    // MARK: 列表分页

    /// 重建列表：头部（标题 / 筛选器这些，条数固定）当场建，条目**一条都不当场建**。
    /// 🔴 切页那一拍里一条都别建：实测一张卡片 ≈0.6ms 构造 + 0.8ms 布局 + 1ms 绘制，
    /// 首屏 30 条就是 70ms 上下，切到「笔记」页会明显顿一下（用户 2026-09-20 报）。
    /// 所以切过去先把页面切开、列表留空，条目按拍补（`scheduleBatch`），每拍只建一小批。
    private func rebuild(_ rows: InspectorRows) {
        Probe.hit("inspector.rebuild")   // 列表整个拆掉重建一次
        for v in listStack.arrangedSubviews { listStack.removeArrangedSubview(v); v.removeFromSuperview() }
        for v in rows.head { addRow(v) }
        pendingItems = rows.items
        // 重建前已经建出多少条，就补回多少条：删一条 / 改一条笔记会重建整张列表，
        // 要是退回第一批，用户滚到的位置就没了。这一段同样按拍补，不在一拍里补几百条。
        restoreTarget = min(loadedItems, rows.items.count)
        loadedItems = 0
        loadMoreIfNeeded()
    }

    private func rebuild(_ views: [NSView]) { rebuild(InspectorRows(head: views)) }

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
    private func lazyItems<T>(_ list: [T], _ make: @escaping (InspectorViewController, T) -> NSView) -> [() -> NSView] {
        list.map { e in { [weak self] in self.map { make($0, e) } ?? NSView() } }
    }

    /// 换了页 / 换了分区 / 换了文档：列表是另一份了，从第一批重来并回到顶部。
    private func resetPaging() {
        loadedItems = 0
        restoreTarget = 0
        pendingItems = []
        listScroll.contentView.scroll(to: .zero)
        listScroll.reflectScrolledClipView(listScroll.contentView)
    }

    private func reloadLocations(_ id: String) {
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
        Probe.hit("inspector.inkSummary")   // 笔迹按页汇总查一次库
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

    // MARK: 信息页

    private func progressText(_ doc: LibDocument) -> String {
        let cur = min(session.currentPageIndex + 1, max(1, doc.pageCount))
        let pct = doc.pageCount > 0 ? Int((Double(cur) / Double(doc.pageCount) * 100).rounded()) : 0
        return "\(cur) / \(doc.pageCount) · \(pct)%"
    }

    private func infoRows(_ doc: LibDocument) -> [NSView] {
        var out: [NSView] = [sectionTitle(L("Document"))]
        out.append(kvRow(L("Title"), doc.title))
        out.append(kvRow(L("Pages"), "\(doc.pageCount)"))
        let progress = kvRow(L("Progress"), progressText(doc))
        progressValue = (progress as? NSStackView)?.arrangedSubviews.last as? NSTextField
        out.append(progress)
        out.append(kvRow(L("Added"), doc.addedAt.formatted(date: .abbreviated, time: .shortened)))
        out.append(kvRow(L("Last Opened"), doc.lastOpenedAt.formatted(date: .abbreviated, time: .shortened)))
        out.append(spacer(14))
        out.append(sectionTitle("\(L("Files")) · \(locations.count)"))
        let hashByVar = Dictionary(variants.map { ($0.id, $0.contentHash) }, uniquingKeysWith: { a, _ in a })
        for l in locations {
            let name = label(URL(fileURLWithPath: l.path).lastPathComponent, .callout)
            name.lineBreakMode = .byTruncatingTail
            var badges: [NSView] = []
            if l.inWorkspace { badges.append(badge(L("In Workspace"), .systemGreen)) }
            else if l.isRelative { badges.append(badge(L("Same Drive"), .systemBlue)) }
            if !l.isValid { badges.append(badge(L("Missing"), .systemOrange)) }
            let hash = label(String((hashByVar[l.variantId] ?? "").prefix(8)), .caption2)
            hash.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize - 2, weight: .regular)
            hash.textColor = .labelColor
            let line = hstack([name] + badges + [flexible(), hash])
            let path = label(workspace.resolvedPath(l), .caption2)
            path.textColor = .labelColor
            path.lineBreakMode = .byTruncatingMiddle
            var buttons: [NSButton] = []
            if locations.count > 1 {   // 至少保留一项
                buttons.append(iconButton("xmark.circle.fill",
                                          l.inWorkspace ? L("Delete this workspace copy") : L("Remove this file entry")) { [weak self] in
                    guard let self, self.locations.count > 1 else { return }
                    self.workspace.deleteLocation(l)
                    self.reloadLocations(doc.id)
                    self.lastSignature = ""
                    self.refresh()
                })
            }
            out.append(InspectorCard(content: vstack([line, path], spacing: 5), buttons: buttons))
        }
        return out
    }

    // MARK: 笔记页

    /// 列表内容的指纹（没变就不重建）。🔴 别拿字符串拼：会话每变一下（翻页也算）都要跑一次，
    /// 上千条笔记时每次都在造一个几十 KB 的串再扔掉；一路 `Hasher` 只出 8 个字节。
    private func notesSignature() -> String {
        let s = session
        var h = Hasher()
        h.combine(notesSection)
        switch notesSection {
        case .text:
            for n in s.textNotes { h.combine(n.id); h.combine(n.updatedAt) }
            switch s.noteTypeFilter {
            case .all: h.combine(0)
            case .only(let id): h.combine(1); h.combine(id)
            }
            for t in s.noteTypes { h.combine(t.id) }
        case .highlight:
            for x in s.highlights { h.combine(x.id); h.combine(x.updatedAt) }
        case .image:
            for x in s.imageNotes { h.combine(x.id); h.combine(x.updatedAt) }
        case .bookmark:
            for b in s.bookmarks { h.combine(b.id); h.combine(b.title); h.combine(b.page) }
        case .review:
            let f = Self.reviewFilter
            h.combine(f.wholeWorkspace); h.combine(f.tag); h.combine(f.period); h.combine(ReviewMark.advanceStep)
            if f.wholeWorkspace { h.combine(s.documentId) }   // 「当前文档」那一行的强调跟着换
            for m in reviewSource() { h.combine(m.id); h.combine(m.updatedAt) }
        case .ink:
            for k in inkSummaries { h.combine(k.page); h.combine(k.count) }
            h.combine(inkExpanded)
        case .scratch:
            for p in s.scratchPads { h.combine(p.id) }
            h.combine(s.scratchStrokes.count)
        case .ai:
            for t in s.aiThreads { h.combine(t.id); h.combine(t.title); h.combine(t.state) }
        }
        return String(h.finalize())
    }

    private func notesRows() -> InspectorRows {
        switch notesSection {
        case .text: return textRows()
        case .highlight: return highlightRows()
        case .image: return imageRows()
        case .bookmark: return bookmarkRows()
        case .review: return reviewRows()
        case .ink: return inkRows()
        case .scratch: return scratchRows()
        case .ai: return aiRows()
        }
    }

    private func jump(_ page: Int, _ frac: Double) { session.jump(page: page, frac: frac, kind: .list) }

    private func textRows() -> InspectorRows {
        let s = session
        let filtered = s.textNotes.filter { n in
            switch s.noteTypeFilter {
            case .all: return true
            case .only(let id): return n.typeId == id
            }
        }
        var head: [NSView] = [sectionTitle("\(L("Text Notes")) · \(filtered.count)")]
        guard !s.textNotes.isEmpty else { head.append(hint(L("No text notes yet."))); return InspectorRows(head: head) }
        head.append(typeFilterButton())
        return InspectorRows(head: head, items: lazyItems(filtered) { me, n in me.textCard(n) })
    }

    private func textCard(_ n: TextNote) -> NSView {
        let s = session
        let t = NoteType.resolve(n.typeId, in: s.noteTypes)
        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.backgroundColor = t.nsColor.cgColor
        dot.layer?.cornerRadius = 4
        dot.widthAnchor.constraint(equalToConstant: 8).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 8).isActive = true
        var head: [NSView] = [dot, symbolLabel(t.icon, String(format: L("Page %d"), n.page + 1))]
        if t.id != NoteType.generalID {
            let tn = label(t.name, .caption1); tn.textColor = .labelColor; head.append(tn)
        }
        var lines: [NSView] = [hstack(head)]
        if !n.text.isEmpty { lines.append(multiline(NoteMarkdown.plain(n.text), .callout, lines: 2)) }
        if !n.quote.isEmpty {
            let q = multiline(n.quote.flattenedQuote, .caption1, lines: 2)
            q.textColor = .labelColor
            lines.append(q)
        }
        var buttons: [NSButton] = []
        if let src = n.source, src.isAI, AIPanelModel.shared.enabled {
            buttons.append(iconButton("bubble.left.and.text.bubble.right", L("Open the AI conversation this came from"),
                                      tint: .labelColor) { [weak self] in self?.openAISource(src) })
        } else if let src = n.source, src.isAgent {
            let b = iconButton("terminal", String(format: L("Written by an agent (%@)"), src.provider), tint: .labelColor) {}
            b.isEnabled = false
            buttons.append(b)
        }
        let id = n.id
        // 编辑：跟图片笔记一样发通知给本会话的阅读区，由它弹批注编辑器（`ReaderView.openNoteEditor`）
        buttons.append(iconButton("pencil.circle.fill", L("Edit this note"), tint: .labelColor) { [weak self] in
            guard let self else { return }
            NotificationCenter.default.post(name: .textNoteEdit,
                                            object: NoteRequest(sessionID: self.session.id, noteID: id))
        })
        buttons.append(iconButton("xmark.circle.fill", L("Delete this note")) { [weak self] in
            guard let s = self?.session else { return }
            s.inkEdit("Delete", kind: .delete) { s.textNotes.removeAll { $0.id == id } }
        })
        let card = InspectorCard(content: vstack(lines, spacing: 5), buttons: buttons)
        card.onTap = { [weak self] in self?.jump(n.page, max(0, Double(n.anchor.minY) - 0.03)) }
        return card
    }

    private func typeFilterButton() -> NSView {
        let s = session
        let title: String
        switch s.noteTypeFilter {
        case .all: title = L("All Types")
        case .only(let id):
            title = id.flatMap { i in s.noteTypes.first { $0.id == i }?.name } ?? L("General")
        }
        let b = NSPopUpButton(frame: .zero, pullsDown: true)
        b.isBordered = false
        b.font = .preferredFont(forTextStyle: .caption1)
        let menu = NSMenu()
        let head = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        head.image = NSImage(systemSymbolName: "line.3.horizontal.decrease.circle", accessibilityDescription: nil)
        menu.addItem(head)
        let all = ClosureMenuItem(L("All Types")) { [weak s] in s?.noteTypeFilter = .all }
        all.image = NSImage(systemSymbolName: "line.3.horizontal.decrease.circle", accessibilityDescription: nil)
        menu.addItem(all)
        let gen = ClosureMenuItem(L("General")) { [weak s] in s?.noteTypeFilter = .only(nil) }
        gen.image = NSImage(systemSymbolName: NoteType.general.iconName, accessibilityDescription: nil)
        menu.addItem(gen)
        for t in s.noteTypes {
            let i = ClosureMenuItem(t.name) { [weak s] in s?.noteTypeFilter = .only(t.id) }
            i.image = NSImage(systemSymbolName: t.icon, accessibilityDescription: nil)
            menu.addItem(i)
        }
        b.menu = menu
        return b
    }

    private func openAIThread(_ t: AIThread) {
        guard let docId = documentId else { return }
        let s = session
        AIPanelModel.shared.present(window: s.windowID)
        AIPanelModel.shared.openThread(t, in: AIBindContext(sessionID: s.id, documentId: docId, docTitle: s.title,
                                                            page: t.page, anchor: t.anchor))
    }

    private func openAISource(_ src: NoteSource) {
        if let tid = src.threadId, let t = session.aiThreads.first(where: { $0.id == tid }) { openAIThread(t); return }
        AIPanelModel.shared.present(window: session.windowID)
        AIPanelModel.shared.openLoose(src.url, provider: src.provider)
    }

    private func highlightRows() -> InspectorRows {
        let s = session
        var head: [NSView] = [sectionTitle("\(L("Highlights")) · \(s.highlights.count)")]
        guard !s.highlights.isEmpty else { head.append(hint(L("No highlights yet."))); return InspectorRows(head: head) }
        return InspectorRows(head: head, items: lazyItems(s.highlights) { me, h in me.highlightCard(h) })
    }

    private func highlightCard(_ h: Highlight) -> NSView {
        let swatch = NSView()
        swatch.wantsLayer = true
        swatch.layer?.backgroundColor = h.color.nsColor.cgColor
        swatch.layer?.cornerRadius = 3
        swatch.widthAnchor.constraint(equalToConstant: 12).isActive = true
        swatch.heightAnchor.constraint(equalToConstant: 12).isActive = true
        var lines: [NSView] = [symbolLabel(h.style.iconName, String(format: L("Page %d"), h.page + 1))]
        if !h.quote.isEmpty {
            let q = multiline(h.quote.flattenedQuote, .caption1, lines: 2)
            q.textColor = .labelColor
            lines.append(q)
        }
        let id = h.id
        let card = InspectorCard(content: hstack([swatch, vstack(lines, spacing: 5)], alignment: .top, spacing: 8),
                                 buttons: [iconButton("xmark.circle.fill", L("Delete this highlight")) { [weak self] in
                                     self?.session.highlights.removeAll { $0.id == id }
                                 }])
        card.onTap = { [weak self] in self?.jump(h.page, max(0, Double(h.anchor.minY) - 0.03)) }
        // 右键：换色 / 换画法 / 删除（与页面上的高亮气泡对应）
        card.menuProvider = { [weak self] in
            let m = NSMenu()
            let colors = NSMenu()
            for item in Highlight.palette {
                colors.addItem(ClosureMenuItem(L(item.name)) { self?.recolor(id, item.color) })
            }
            let c = NSMenuItem(title: L("Highlight Color"), action: nil, keyEquivalent: "")
            c.submenu = colors
            m.addItem(c)
            let styles = NSMenu()
            for st in HighlightStyle.allCases {
                let i = ClosureMenuItem(st.title) { self?.restyle(id, st) }
                i.state = h.style == st ? .on : .off
                styles.addItem(i)
            }
            let sm = NSMenuItem(title: L("Mark"), action: nil, keyEquivalent: "")
            sm.submenu = styles
            m.addItem(sm)
            m.addItem(ClosureMenuItem(L("Delete Highlight")) { self?.session.highlights.removeAll { $0.id == id } })
            return m
        }
        return card
    }

    private func recolor(_ id: UUID, _ c: InkColor) {
        guard let i = session.highlights.firstIndex(where: { $0.id == id }), session.highlights[i].color != c else { return }
        session.highlights[i].color = c
        session.highlights[i].updatedAt = .now
    }

    private func restyle(_ id: UUID, _ st: HighlightStyle) {
        guard let i = session.highlights.firstIndex(where: { $0.id == id }), session.highlights[i].style != st else { return }
        session.highlights[i].style = st
        session.highlights[i].updatedAt = .now
    }

    private func imageRows() -> InspectorRows {
        let s = session
        var head: [NSView] = [sectionTitle("\(L("Image Notes")) · \(s.imageNotes.count)")]
        guard !s.imageNotes.isEmpty else {
            head.append(hint(L("No image notes yet. ⌥⇧-drag on a page to clip one, or drop an image file onto a page.")))
            return InspectorRows(head: head)
        }
        return InspectorRows(head: head, items: lazyItems(s.imageNotes) { me, n in me.imageCard(n) })
    }

    /// 缩略图在这里才读盘 / 才解码——分页之后没滚到的图片笔记就不读（`ImageThumbCache` 仍然负责缓存，
    /// 解好了 `InspectorImageThumb` 自己换上）。
    private func imageCard(_ n: ImageNote) -> NSView {
        let info = workspace.imageInfo(sha256: n.image)
        let thumb = InspectorImageThumb(url: info?.url, side: 48)
        let title = multiline(n.caption.isEmpty ? n.sourceLabel : NoteMarkdown.plain(n.caption), .callout, lines: 2)
        let sub = label(n.caption.isEmpty ? String(format: L("Page %d"), n.page + 1)
                                          : "\(String(format: L("Page %d"), n.page + 1)) · \(n.sourceLabel)", .caption1)
        sub.textColor = .labelColor
        let req: (Notification.Name) -> Void = { [weak self] name in
            guard let self else { return }
            NotificationCenter.default.post(name: name, object: NoteRequest(sessionID: self.session.id, noteID: n.id))
        }
        let id = n.id
        let delete: () -> Void = { [weak self] in
            guard let s = self?.session else { return }
            s.inkEdit("Delete Image Note", kind: .delete) { s.imageNotes.removeAll { $0.id == id } }
        }
        let card = InspectorCard(content: hstack([thumb, vstack([title, sub], spacing: 2)], alignment: .top, spacing: 8),
                                 buttons: [iconButton("pencil.circle.fill", L("Edit this image note"), tint: .labelColor) { req(.imageNoteEdit) },
                                           iconButton("xmark.circle.fill", L("Delete this image note"), action: delete)])
        // 图片笔记摆到视口中间（贴顶看不全图，用户 2026-10-13）；导入的是点锚，高 0 = 对准落点
        card.onTap = { [weak self] in
            self?.session.jump(page: n.page, frac: Double(n.anchor.minY), kind: .list, centerSpan: Double(n.anchor.height))
        }
        card.menuProvider = {
            let m = NSMenu()
            m.addItem(ClosureMenuItem(L("Edit…")) { req(.imageNoteEdit) })
            let v = ClosureMenuItem(L("View Full Size")) { req(.imageNoteView) }
            v.isEnabled = info != nil
            m.autoenablesItems = false
            m.addItem(v)
            m.addItem(.separator())
            m.addItem(ClosureMenuItem(L("Delete Image Note"), action: delete))
            return m
        }
        return card
    }

    private func bookmarkRows() -> InspectorRows {
        let s = session
        var head: [NSView] = [sectionTitle("\(L("Bookmarks")) · \(s.bookmarks.count)")]
        let add = NSButton(title: L("Add Bookmark"), image: NSImage(systemSymbolName: "bookmark", accessibilityDescription: nil) ?? NSImage(),
                           target: self, action: #selector(addBookmark))
        add.isBordered = false
        add.contentTintColor = .labelColor
        add.imagePosition = .imageLeading
        head.append(add)
        guard !s.bookmarks.isEmpty else { head.append(hint(L("No bookmarks yet."))); return InspectorRows(head: head) }
        return InspectorRows(head: head, items: lazyItems(s.bookmarks) { me, b in me.bookmarkCard(b) })
    }

    private func bookmarkCard(_ b: Bookmark) -> NSView {
        let sub = label(String(format: L("Page %d"), b.page + 1), .caption1)
        sub.textColor = .labelColor
        let card = InspectorCard(content: vstack([symbolLabel("bookmark.fill", b.title), sub], spacing: 2),
                                 buttons: [iconButton("pencil.circle.fill", L("Rename this bookmark"), tint: .labelColor) { [weak self] in
                                               self?.session.beginBookmarkRename(b)
                                           },
                                           iconButton("xmark.circle.fill", L("Delete this bookmark")) { [weak self] in
                                               self?.session.deleteBookmark(id: b.id)
                                           }])
        card.onTap = { [weak self] in self?.session.jump(page: b.page, frac: b.frac, kind: .toc, label: b.title) }
        return card
    }

    // MARK: 回顾（`TOC-REVIEW-PLAN.md §3`）

    /// 筛选前的全部回顾点：当前文档 = 会话里那份；整个工作区 = 读库（有缓存）。
    private func reviewSource() -> [ReviewMark] {
        guard Self.reviewFilter.wholeWorkspace else { return session.reviewMarks }
        if let c = allReviewsCache { return c }
        let all = workspace.allReviewMarks()
        allReviewsCache = all
        return all
    }

    private func reviewRows() -> InspectorRows {
        let s = session
        let f = Self.reviewFilter
        let source = reviewSource()
        let titles = Dictionary(workspace.documents.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        let shown = source.filter(f.matches).sorted { a, b in
            if a.period != b.period { return a.period < b.period }
            if a.documentId != b.documentId {
                return (titles[a.documentId] ?? "").localizedStandardCompare(titles[b.documentId] ?? "") == .orderedAscending
            }
            return ReviewMark.before(a, b)
        }
        var head: [NSView] = [sectionTitle("\(L("Reviews")) · \(shown.count)")]
        let add = NSButton(title: L("Add Review Point"), image: NSImage(systemSymbolName: "plus.circle", accessibilityDescription: nil) ?? NSImage(),
                           target: self, action: #selector(addReviewAtCurrent))
        add.isBordered = false
        add.contentTintColor = .labelColor
        add.imagePosition = .imageLeading
        add.isEnabled = s.documentId != nil
        head.append(add)
        // 面板窄：两个一行
        head.append(hstack([reviewScopeButton(), reviewTagButton(source)], spacing: 2))
        head.append(hstack([reviewPeriodButton(source), reviewStepButton()], spacing: 2))
        guard !shown.isEmpty else {
            head.append(hint(source.isEmpty ? L("No review points yet. Right-click a page and choose Add Review Point Here.")
                                            : L("No review points match the filter.")))
            return InspectorRows(head: head)
        }
        return InspectorRows(head: head, items: lazyItems(shown) { me, m in
            me.reviewCard(m, docTitle: f.wholeWorkspace ? titles[m.documentId] : nil)
        })
    }

    private func reviewCard(_ m: ReviewMark, docTitle: String?) -> NSView {
        let periodLabel = label(String(format: L("Period %d"), m.period), .subheadline)
        periodLabel.textColor = .labelColor
        var rows: [NSView] = [hstack([badge(m.tag, .controlAccentColor), periodLabel])]
        if !m.remark.isEmpty { rows.append(multiline(m.remark, .body, lines: 3)) }
        var sub = String(format: L("Page %d"), m.page + 1)
        if let docTitle { sub = "\(docTitle) · \(sub)" }
        if m.reviews > 0 { sub += " · " + String(format: L("Reviewed %d time(s)"), m.reviews) }
        let subLabel = label(sub, .caption1)
        subLabel.textColor = .labelColor
        subLabel.lineBreakMode = .byTruncatingMiddle
        rows.append(subLabel)
        let step = ReviewMark.advanceStep
        let card = InspectorCard(content: vstack(rows, spacing: 3),
                                 buttons: [iconButton("checkmark.circle.fill", String(format: L("Reviewed — move to period %d"), m.period + step),
                                                      tint: .controlAccentColor) { [weak self] in
                                               guard let self else { return }
                                               TOCReviewActions.advanceReview(m, self.workspace, window: self.view.window)
                                           },
                                           iconButton("pencil.circle.fill", L("Edit this review point"), tint: .labelColor) { [weak self] in
                                               guard let self else { return }
                                               TOCReviewActions.editReview(m, self.workspace, window: self.view.window)
                                           },
                                           iconButton("xmark.circle.fill", L("Delete this review point")) { [weak self] in
                                               guard let self else { return }
                                               TOCReviewActions.deleteReview(m, self.workspace, window: self.view.window)
                                           }])
        card.onTap = { [weak self] in self?.openReview(m) }
        return card
    }

    /// 点一条回顾：本篇就地跳；别的文档先打开（与链接、MCP 共用 `showDocument`）再跳。
    private func openReview(_ m: ReviewMark) {
        if m.documentId == session.documentId {
            session.jump(page: m.page, frac: m.frac, kind: .list, label: m.tag)
            return
        }
        guard let delegate = AppDelegate.shared, workspace.document(id: m.documentId) != nil,
              let (_, tab) = try? delegate.showDocument(m.documentId, in: workspace, activate: true) else { NSSound.beep(); return }
        tab.session.jump(page: m.page, frac: m.frac, kind: .list, label: m.tag)
    }

    @objc private func addReviewAtCurrent() {
        let s = session
        let mark = s.currentMark
        TOCReviewActions.addReview(s, workspace, page: mark.page, frac: mark.frac, window: view.window)
    }

    private func setReviewFilter(_ change: (inout ReviewFilter) -> Void) {
        change(&Self.reviewFilter)
        lastSignature = ""
        resetPaging()
        refresh()
    }

    /// 下拉按钮（Inspector 里筛选器的统一样式：无边框、小字、第一项 = 标题）。
    private func filterPopup(_ title: String, symbol: String, items: [(String, Bool, () -> Void)]) -> NSPopUpButton {
        let b = NSPopUpButton(frame: .zero, pullsDown: true)
        b.isBordered = false
        b.font = .preferredFont(forTextStyle: .caption1)
        let menu = NSMenu()
        let head = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        head.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        menu.addItem(head)
        for (t, on, act) in items {
            let i = ClosureMenuItem(t, action: act)
            i.state = on ? .on : .off
            menu.addItem(i)
        }
        b.menu = menu
        return b
    }

    private func reviewScopeButton() -> NSView {
        let f = Self.reviewFilter
        return filterPopup(f.wholeWorkspace ? L("Whole Workspace") : L("This Document"), symbol: "scope", items: [
            (L("This Document"), !f.wholeWorkspace, { [weak self] in self?.setReviewFilter { $0.wholeWorkspace = false } }),
            (L("Whole Workspace"), f.wholeWorkspace, { [weak self] in self?.setReviewFilter { $0.wholeWorkspace = true } }),
        ])
    }

    private func reviewTagButton(_ source: [ReviewMark]) -> NSView {
        let f = Self.reviewFilter
        let tags = Array(Set(source.map(\.tag))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var items: [(String, Bool, () -> Void)] = [(L("All Tags"), f.tag == nil, { [weak self] in self?.setReviewFilter { $0.tag = nil } })]
        for t in tags { items.append((t, f.tag == t, { [weak self] in self?.setReviewFilter { $0.tag = t } })) }
        if let t = f.tag, !tags.contains(t) { items.append((t, true, {})) }
        return filterPopup(f.tag ?? L("All Tags"), symbol: "tag", items: items)
    }

    private func reviewPeriodButton(_ source: [ReviewMark]) -> NSView {
        let f = Self.reviewFilter
        let periods = Array(Set(source.filter { f.tag == nil || $0.tag == f.tag }.map(\.period))).sorted()
        var items: [(String, Bool, () -> Void)] = [(L("All Periods"), f.period == nil, { [weak self] in self?.setReviewFilter { $0.period = nil } })]
        for p in periods { items.append((String(format: L("Period %d"), p), f.period == p, { [weak self] in self?.setReviewFilter { $0.period = p } })) }
        if let p = f.period, !periods.contains(p) { items.append((String(format: L("Period %d"), p), true, {})) }
        return filterPopup(f.period.map { String(format: L("Period %d"), $0) } ?? L("All Periods"), symbol: "number", items: items)
    }

    /// 「看完后推几期」：常用几档 + 自己填。
    private func reviewStepButton() -> NSView {
        let k = ReviewMark.advanceStep
        var choices = [1, 2, 3, 5, 7, 10]
        if !choices.contains(k) { choices.append(k); choices.sort() }
        var items: [(String, Bool, () -> Void)] = choices.map { n in
            (String(format: L("Move %d period(s) when reviewed"), n), n == k, { [weak self] in
                ReviewMark.advanceStep = n
                self?.setReviewFilter { _ in }
            })
        }
        items.append((L("Custom…"), false, { [weak self] in self?.askReviewStep() }))
        return filterPopup(String(format: L("Move %d period(s) when reviewed"), k), symbol: "forward", items: items)
    }

    private func askReviewStep() {
        let a = NSAlert()
        a.messageText = L("Periods to Move When Reviewed")
        a.addButton(withTitle: L("OK"))
        a.addButton(withTitle: L("Cancel"))
        let field = NSTextField(string: "\(ReviewMark.advanceStep)")
        let fmt = NumberFormatter()
        fmt.allowsFloats = false
        fmt.minimum = 1
        fmt.maximum = 999
        field.formatter = fmt
        field.frame = NSRect(x: 0, y: 0, width: 120, height: 24)
        a.accessoryView = field
        a.window.initialFirstResponder = field
        let apply: (NSApplication.ModalResponse) -> Void = { [weak self] r in
            guard r == .alertFirstButtonReturn, let n = Int(field.stringValue), n >= 1 else { return }
            ReviewMark.advanceStep = n
            self?.setReviewFilter { _ in }
        }
        if let w = view.window { a.beginSheetModal(for: w, completionHandler: apply) } else { apply(a.runModal()) }
    }

    private func inkRows() -> InspectorRows {
        let total = inkSummaries.reduce(0) { $0 + $1.count }
        let title = NSButton(title: "\(L("Ink")) · \(total)", target: self, action: #selector(toggleInk))
        title.setButtonType(.pushOnPushOff)
        title.bezelStyle = .disclosure
        title.state = inkExpanded ? .on : .off
        title.imagePosition = .imageLeading
        title.font = .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .semibold)
        var head: [NSView] = [title]
        guard inkExpanded else { return InspectorRows(head: head) }
        guard !inkSummaries.isEmpty else { head.append(hint(L("No ink yet."))); return InspectorRows(head: head) }
        return InspectorRows(head: head, items: lazyItems(inkSummaries) { me, s in me.inkCard(s) })
    }

    private func inkCard(_ s: InkPageSummary) -> NSView {
        var parts: [NSView] = [symbolLabel("pencil.tip", String(format: L("Page %d"), s.page + 1)), flexible()]
        for c in s.colors.prefix(6) {
            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.backgroundColor = c.nsColor.cgColor
            dot.layer?.cornerRadius = 5
            dot.widthAnchor.constraint(equalToConstant: 10).isActive = true
            dot.heightAnchor.constraint(equalToConstant: 10).isActive = true
            parts.append(dot)
        }
        let n = label("\(s.count)", .caption1)
        n.textColor = .labelColor
        parts.append(n)
        let page = s.page
        let card = InspectorCard(content: hstack(parts), buttons: [iconButton("xmark.circle.fill", L("Delete ink on this page")) { [weak self] in
            guard let sess = self?.session else { return }
            sess.inkEnsureLoaded?(page)   // 不在装载窗口里的页先补读，走内存这条路才可撤销
            sess.inkEdit("Delete", kind: .delete) { sess.strokes.removeAll { $0.page == page } }
        }], plain: true)
        card.onTap = { [weak self] in self?.jump(s.page, max(0, s.minY - 0.05)) }
        return card
    }

    @objc private func toggleInk() {
        inkExpanded.toggle()
        lastSignature = ""
        refresh()
    }

    private func scratchRows() -> InspectorRows {
        let s = session
        // 画板笔记标签：会话里那张「纸」就是画板本身，不能在这里当草稿纸列出来（删它 = 删掉整篇画板的笔迹）
        if s.isBoard {
            return InspectorRows(head: [sectionTitle(L("Scratchpads")), hint(L("Boards have no scratchpads."))])
        }
        var head: [NSView] = [sectionTitle("\(L("Scratchpads")) · \(s.scratchPads.count)")]
        guard !s.scratchPads.isEmpty else {
            head.append(hint(L("No scratchpads yet. Right-click in the page to add one.")))
            return InspectorRows(head: head)
        }
        let pads = Array(s.scratchPads.enumerated())
        return InspectorRows(head: head, items: lazyItems(pads) { me, e in me.scratchCard(e.element, index: e.offset) })
    }

    private func scratchCard(_ pad: ScratchPad, index: Int) -> NSView {
        let s = session
        let count = s.scratchStrokes.count { $0.padId == pad.id }
        let n = label("\(count)", .caption1)
        n.textColor = .labelColor
        let id = pad.id
        let card = InspectorCard(content: hstack([symbolLabel("square.and.pencil", pad.displayName(index: index)), flexible(), n]),
                                 buttons: [iconButton("scope", L("Go to anchor"), tint: .labelColor) { [weak self] in
                                               self?.jump(pad.anchorPage, pad.anchorY)
                                           },
                                           iconButton("xmark.circle.fill", L("Delete this scratchpad and its ink")) { [weak self] in
                                               guard let s = self?.session else { return }
                                               if s.openPadID == id { s.openPadID = nil; s.scratchLive = nil }
                                               s.scratchPads.removeAll { $0.id == id }
                                               s.scratchStrokes.removeAll { $0.padId == id }
                                           }], plain: true)
        card.toolTip = String(format: L("Open · anchored on page %d"), pad.anchorPage + 1)
        card.onTap = { [weak self] in self?.session.openPadID = id }
        return card
    }

    private func aiRows() -> InspectorRows {
        let s = session
        var head: [NSView] = [sectionTitle("\(L("AI Chats")) · \(s.aiThreads.count)")]
        guard !s.aiThreads.isEmpty else {
            head.append(hint(L("No AI chats yet. Right-click in the page to start one.")))
            return InspectorRows(head: head)
        }
        return InspectorRows(head: head, items: lazyItems(s.aiThreads) { me, t in me.aiCard(t) })
    }

    private func aiCard(_ t: AIThread) -> NSView {
        let p = label(String(format: L("p.%d"), t.page + 1), .caption1)
        p.textColor = .labelColor
        let icon = t.state == .suspect ? "exclamationmark.bubble" : "bubble.left.and.text.bubble.right"
        let id = t.id
        let card = InspectorCard(content: hstack([symbolLabel(icon, t.hasTitle ? t.title : L("Untitled chat")), flexible(), p]),
                                 buttons: [iconButton("scope", L("Go to anchor"), tint: .labelColor) { [weak self] in
                                               self?.jump(t.page, Double(t.anchor.minY))
                                           },
                                           iconButton("xmark.circle.fill", L("Unbind (the conversation itself stays on the platform)")) { [weak self] in
                                               self?.session.aiThreads.removeAll { $0.id == id }
                                           }], plain: true)
        card.toolTip = t.state == .suspect ? L("This conversation may no longer exist.") : t.url
        card.onTap = { [weak self] in self?.openAIThread(t) }
        return card
    }

    // MARK: 小零件

    private func label(_ s: String, _ style: NSFont.TextStyle) -> NSTextField {
        let t = NSTextField(labelWithString: s)
        t.font = .preferredFont(forTextStyle: style)
        t.lineBreakMode = .byTruncatingTail
        t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return t
    }

    private func multiline(_ s: String, _ style: NSFont.TextStyle, lines: Int) -> NSTextField {
        let t = NSTextField(wrappingLabelWithString: s)
        t.font = .preferredFont(forTextStyle: style)
        t.maximumNumberOfLines = lines
        t.lineBreakMode = .byTruncatingTail
        t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return t
    }

    private func symbolLabel(_ symbol: String, _ text: String) -> NSView {
        let img = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        img.symbolConfiguration = .init(textStyle: .callout)
        return hstack([img, label(text, .callout)], spacing: 4)
    }

    private func sectionTitle(_ s: String) -> NSTextField {
        let t = label(s, .subheadline)
        t.font = .systemFont(ofSize: t.font?.pointSize ?? 11, weight: .semibold)
        t.textColor = .labelColor
        return t
    }

    private func hint(_ s: String) -> NSTextField {
        let t = multiline(s, .callout, lines: 0)
        t.textColor = .labelColor
        return t
    }

    private func kvRow(_ k: String, _ v: String) -> NSView {
        let kl = label(k, .callout)
        kl.textColor = .labelColor
        kl.setContentCompressionResistancePriority(.required, for: .horizontal)
        let vl = multiline(v, .callout, lines: 0)
        vl.alignment = .right
        return hstack([kl, flexible(), vl], alignment: .firstBaseline, spacing: 12)
    }

    private func badge(_ text: String, _ color: NSColor) -> NSView {
        let t = NSTextField(labelWithString: text)
        t.font = .preferredFont(forTextStyle: .caption2)
        t.textColor = color
        t.wantsLayer = true
        t.setContentCompressionResistancePriority(.required, for: .horizontal)
        let box = NSView()
        box.wantsLayer = true
        box.layer?.backgroundColor = color.withAlphaComponent(0.2).cgColor
        box.layer?.cornerRadius = 7
        t.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(t)
        NSLayoutConstraint.activate([
            t.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 5),
            t.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -5),
            t.topAnchor.constraint(equalTo: box.topAnchor, constant: 1),
            t.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -1),
        ])
        return box
    }

    private func iconButton(_ symbol: String, _ tip: String, tint: NSColor = .labelColor,
                            action: @escaping () -> Void) -> NSButton {
        let b = ClosureButton(action: action)
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        b.imagePosition = .imageOnly
        b.isBordered = false
        b.contentTintColor = tint
        b.toolTip = tip
        return b
    }

    private func hstack(_ v: [NSView], alignment: NSLayoutConstraint.Attribute = .centerY, spacing: CGFloat = 6) -> NSStackView {
        let s = NSStackView(views: v)
        s.orientation = .horizontal
        s.alignment = alignment
        s.spacing = spacing
        return s
    }

    private func vstack(_ v: [NSView], spacing: CGFloat) -> NSStackView {
        let s = NSStackView(views: v)
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = spacing
        return s
    }

    private func flexible() -> NSView {
        let v = NSView()
        v.setContentHuggingPriority(.init(1), for: .horizontal)
        v.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        return v
    }

    private func spacer(_ h: CGFloat) -> NSView {
        let v = NSView()
        v.heightAnchor.constraint(equalToConstant: h).isActive = true
        return v
    }
}

/// Inspector 列表的一段内容：`head` 是条数固定的头部（分区标题、筛选器、空列表提示），
/// `items` 是条目**怎么建**而不是建好的视图——建不建由滚动位置决定（见 `InspectorViewController.rebuild`）。
struct InspectorRows {
    var head: [NSView] = []
    var items: [() -> NSView] = []
}

/// Inspector 里的一张条目卡片：淡色圆角底 + 内容（点它 = `onTap`）+ 右侧小按钮；右键 `menuProvider`。
/// `plain` = 不要底色（笔迹 / 草稿纸 / AI 这些一行一条的列表，原版就没有卡片底）。
final class InspectorCard: NSView {
    var onTap: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?

    init(content: NSView, buttons: [NSButton], plain: Bool = false) {
        super.init(frame: .zero)
        wantsLayer = true
        if !plain {
            // 🔴 卡片底用**系统材质**，别用 `quaternaryLabelColor` 那种淡色（它本身就是半透明标签色，
            // 再乘 0.5 之后在 Inspector 的材质底上根本看不出有块，文字跟着糊成一片：用户 2026-09-20 报）。
            let bg = NSVisualEffectView()
            bg.material = .contentBackground
            bg.blendingMode = .withinWindow
            bg.state = .followsWindowActiveState
            bg.wantsLayer = true
            bg.layer?.cornerRadius = 7
            bg.translatesAutoresizingMaskIntoConstraints = false
            addSubview(bg)
            NSLayoutConstraint.activate([
                bg.leadingAnchor.constraint(equalTo: leadingAnchor),
                bg.trailingAnchor.constraint(equalTo: trailingAnchor),
                bg.topAnchor.constraint(equalTo: topAnchor),
                bg.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
        // 🔴 按钮**用约束钉在右上角**，不要靠 stack view 里 content 拉不拉得开（短文本的条目里
        // 删除按钮会跟在文字屁股后面，不在右边：用户 2026-09-20 报「文字笔记的关闭按钮要右对齐」）。
        let padH: CGFloat = plain ? 0 : 10
        let padV: CGFloat = plain ? 2 : 10   // 8 → 10：卡片显得挤（Files / 高亮两处用户实测）
        content.setContentHuggingPriority(.init(1), for: .horizontal)
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        var cs: [NSLayoutConstraint] = [
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: padH),
            content.topAnchor.constraint(equalTo: topAnchor, constant: padV),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -padV),
        ]
        if buttons.isEmpty {
            cs.append(content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -padH))
        } else {
            // 🔴 **别用 NSStackView 装这几枚按钮**：它按 gravity area 分布，一枚按钮时碰巧贴右、
            // 加到两枚就把它们按在左侧、跟在文字屁股后面（用户 2026-09-20 两次报「按钮没贴右」）。
            // 逐枚从右往左用约束钉死，与内容宽度无关。
            var anchor = trailingAnchor
            var gap = -padH
            for b in buttons.reversed() {
                b.setContentHuggingPriority(.required, for: .horizontal)
                b.setContentCompressionResistancePriority(.required, for: .horizontal)
                b.translatesAutoresizingMaskIntoConstraints = false
                addSubview(b)
                cs += [
                    b.trailingAnchor.constraint(equalTo: anchor, constant: gap),
                    b.topAnchor.constraint(equalTo: topAnchor, constant: padV),
                    b.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -padV),
                ]
                anchor = b.leadingAnchor
                gap = -4
            }
            // content 优先撑到最左那枚按钮旁边（低优先级，放不下时收缩）；按钮的位置是 required，跑不掉
            let fill = content.trailingAnchor.constraint(equalTo: anchor, constant: -6)
            fill.priority = .defaultLow
            cs += [fill, content.trailingAnchor.constraint(lessThanOrEqualTo: anchor, constant: -6)]
        }
        NSLayoutConstraint.activate(cs)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onTap?() }
    }

    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }
}

/// 带闭包的按钮。
final class ClosureButton: NSButton {
    private let handler: () -> Void
    init(action: @escaping () -> Void) {
        handler = action
        super.init(frame: .zero)
        target = self
        self.action = #selector(fire)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }
    @objc private func fire() { handler() }
}

/// flipped 的竖排栈（放在滚动视图里从顶上往下排）。
final class FlippedStackView: NSStackView {
    override var isFlipped: Bool { true }
}

/// 菜单打开前现填内容（`NSMenuDelegate.menuNeedsUpdate`）。
final class MenuFeeder: NSObject, NSMenuDelegate {
    private let fill: (NSMenu) -> Void
    init(_ fill: @escaping (NSMenu) -> Void) { self.fill = fill }
    func menuNeedsUpdate(_ menu: NSMenu) { fill(menu) }
}

#if DEBUG
// MARK: - 自测用的访问口（`Sources/SelfTest/`，只在 Debug 包里有）
extension InspectorViewController {
    /// 信息页「进度」那一格此刻的文字。
    var selfTestProgressText: String? { progressValue?.stringValue }
}
#endif
