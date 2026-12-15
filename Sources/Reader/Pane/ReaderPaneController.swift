import AppKit
import Combine
import UniCore
import UniStore

/// 阅读窗格（分栏的中间那段，AppKit 版，替代 SwiftUI `ReaderPane`）：
/// 当前标签的阅读区（`ReaderView`）或空白提示 + 查找条 + 角标 + 书签命名框 + 两种确认弹窗，
/// 以及归这一层认领的菜单命令（夜间 / 画板 / 跳转 / 书签 / 扫描页对齐）。
///
/// 阅读区**铺满整个窗格**（伸到侧栏 / Inspector 的玻璃与工具栏底下，Preview 式）；浮在上面的部件
/// 摆在安全区里（让开侧栏与工具栏）。
@MainActor
final class ReaderPaneController: NSViewController {
    let tabs: TabsModel
    let chrome: WindowChrome
    let refWindow: RefWindowModel
    let jumpPanel: JumpHistoryPanel
    let app: AppModel
    let workspace: WorkspaceManager
    var onRelocate: (LibDocument) -> Void = { _ in }
    var onIngest: ([URL]) -> Void = { _ in }

    private(set) var readerView: ReaderView?
    /// 整页内容：Markdown 笔记的编辑区（v15）、习题的练习 / 列表页（v20）、日程（v26）、网页、图片——标签在显示哪一种，
    /// 窗格里就是哪一个（与阅读区、画板的纸互斥）。🔴 **只有这一个槽位**（清理方案 65.6 / `reader.md` B11）：
    /// 原来五种各一个可选属性，`refresh()` 里五段「换了就拆旧建新」、布局里五段同样的摆法。装卸见 `ReaderPaneController+Page.swift`。
    var page: PaneContentView?
    /// 下面五个按种类从 `page` 取（别处要用各自的方法：查找、草稿纸那一块、缩放）。
    var mdView: MarkdownDocView? { page as? MarkdownDocView }
    var exView: ExerciseTabView? { page as? ExerciseTabView }
    var schedView: ScheduleTabView? { page as? ScheduleTabView }
    var webView: WebDocView? { page as? WebDocView }
    var imageView: ImageTabView? { page as? ImageTabView }
    /// `webView` 属于哪个标签（`DocTabModel.id`）。
    var webViewTab: UUID?
    /// 整页内容接着的一次性请求（日程的去处，`ReaderPaneController+Page`）；换掉那一页就断开。
    var pageEvents: AnyCancellable?
    /// 切走的网页标签：`WKWebView` 藏起来留着（按标签 id），切回来直接显示，不重新载入、不重跑页面脚本
    /// （重新载入要等页面重查数据、再滚回原位，切一次抖一下，2026-11-24 用户要求保留）。标签关了 / 换了别的内容才拆。
    var parkedWebViews: [UUID: WebDocView] = [:]
    /// 鼠标侧键（后退 / 前进键）的事件监听，见 `installMouseNavigation`。
    private var mouseNavMonitor: Any?
    let placeholder = PlaceholderView()
    /// ⌘F 查找栏（`FindBar`）：挂在当前内容的滚动视图上（PDF 阅读区 / 笔记编辑区），换标签跟过去。
    private let findBar = FindBar()
    /// 用户开着查找栏（⌘F 打开，完成 / Esc 收起）；换标签不收。
    private(set) var findBarShown = false
    /// 查找栏眼下挂在哪个滚动视图上。
    private weak var findHost: NSScrollView?
    private let badge = StatusBadgeView()
    /// 参考窗覆盖层 / 跳转历史：摆在安全区里（让开工具栏与左右两侧栏），身份跟窗口走（切标签不重建）。
    let floating = FloatingLayerView()
    private var refCard: RefCard!
    /// 笔架：有 PDF 时浮在阅读区上（设备级全局状态，图层按当前文档）。
    private var penRack: PenRackNSView?
    /// 开着的草稿纸（盖满阅读区，笔架仍在它上面可用）。
    private(set) var scratchPad: ScratchPadNSView?
    private var jumpCard: JumpHistoryCard!
    /// 搜索结果浮窗（PDF 搜索命中多、散得开时按页列出来点着跳）。
    private let searchCard = SearchResultsCard()
    private var bookmarkSheet: NSWindow?
    private var alertShowing = false
    /// 「跳转到指定页」的输入框正开着（⌃G 连按不叠第二张）。与 `alertShowing` 分开：
    /// 那一个是「文件已变化 / 扫描页对齐」两张**被动**弹窗的互斥位，这一张是用户主动按出来的。
    private var gotoPageShowing = false

    private var bag = Set<AnyCancellable>()
    private var observers: [NSObjectProtocol] = []
    /// 同一拍里的多次刷新要求合并成下一拍一次。
    private lazy var refresher = CoalescedRefresh { [weak self] in self?.refresh() }

    init(tabs: TabsModel, chrome: WindowChrome, refWindow: RefWindowModel, jumpPanel: JumpHistoryPanel,
         app: AppModel, workspace: WorkspaceManager) {
        self.tabs = tabs
        self.chrome = chrome
        self.refWindow = refWindow
        self.jumpPanel = jumpPanel
        self.app = app
        self.workspace = workspace
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    var tab: DocTabModel { tabs.tab }
    var session: DocSession { tab.session }

    override func loadView() {
        let v = ReaderPaneRootView()
        v.onDrop = { [weak self] urls in self?.onIngest(urls) }
        v.onLayout = { [weak self] in self?.layoutChrome() }
        view = v
        placeholder.isHidden = true
        for sub in [placeholder, badge, floating] as [NSView] { v.addSubview(sub) }
        refCard = RefCard(model: refWindow, workspace: workspace)
        refCard.currentDocID = { [weak self] in self?.tab.docID }
        refCard.onGotoMain = { [weak self] page in self?.session.jump(page: page, frac: 0, kind: .list) }
        jumpCard = JumpHistoryCard(panel: jumpPanel)
        for sub in [searchCard.card, jumpCard.card, refCard.card, refCard.bubble] as [NSView] { floating.addSubview(sub) }
        floating.onLayout = { [weak self] size in
            self?.refCard.layout(in: size)
            self?.jumpCard.layout(in: size)
            self?.searchCard.layout(in: size)
        }
        searchCard.onOpenChange = { [weak self] in self?.queueRefresh() }
        badge.isHidden = true
        findBar.onQuery = { [weak self] q in self?.setSearchQuery(q) }
        findBar.onNext = { [weak self] in self?.nextMatch() }
        findBar.onPrevious = { [weak self] in self?.prevMatch() }
        findBar.onDone = { [weak self] in self?.hideFindBar() }
        findBar.onToggleList = { [weak self] in self?.toggleSearchResultsList() }
        installObservers()
        refresh()
    }

    // MARK: 订阅（标签 / 会话 / 窗口 / 偏好）

    private func installObservers() {
        bindSession()
        chrome.$isKeyWindow
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.queueRefresh() }
            .store(in: &bag)
        // md 笔记改名 / 被删 / 新导入 → 侧栏与窗口标题（= 系统标签上的名字）跟着变
        workspace.$noteTrees
            .map { $0.flatMap { $0.root.allNotes.map(\.id) } }
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.tab.closeMarkdownIfGone()
                self?.queueRefresh()
            }
            .store(in: &bag)
        // 网页改名 / 重新导入 / 被删 / 同步来了新版 → 标签与网页视图跟着变
        workspace.$webDocs
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.tab.closeWebDocIfGone()
                self?.queueRefresh()
            }
            .store(in: &bag)
        // 平板跟随的是哪个标签（`padSession` 是计算属性，跟着 AppModel 的变化走；刷新本来就合并到下一拍）。
        // 这三条是全 App 一份的变化，每个标签的窗格都收到：后台标签只记一笔，切过来再刷（`prepareToShow`）
        app.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.queueRefreshIfFront() }
            .store(in: &bag)
        let nc = NotificationCenter.default
        // 设置 ›「平滑滚动跟随」：刷新时交给阅读区（`readerPart`）。窗格读的设置只有这一项
        Prefs.changes(Self.scrollInterpKey).sink { [weak self] in self?.queueRefreshIfFront() }.store(in: &bag)
        observers.append(nc.addObserver(forName: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil,
                                        queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.queueRefreshIfFront() }
        })
        // 服务器工作区的书在下载：占位页跟着显示百分比（只在当前标签就是那本时刷新）；下完了开着它的标签重新载入
        ServerSyncCoordinator.shared.$downloads
            .receive(on: DispatchQueue.main)
            .sink { [weak self] all in
                guard let self, let folder = self.workspace.folder, let id = self.tab.missingDoc?.id else { return }
                let now = all[WorkspaceRegistry.key(folder)]?[id]
                guard now != self.shownDownload else { return }
                self.shownDownload = now
                self.queueRefresh()
            }
            .store(in: &bag)
        workspace.events
            .sink { [weak self] e in
                guard let self, case .pdfDownloaded(let id) = e else { return }
                if self.serverDownloadError?.docId == id { self.serverDownloadError = nil }
                if self.tab.docID == id, self.tab.missingDoc != nil { self.tab.reload() }
            }
            .store(in: &bag)
        // 菜单命令（书签 / 跳页 / 返回 / 画板模式 / 扫描页…）走响应者链，由 `ReaderWindowController` 直接调本对象（`NATIVE-TABS-PLAN.md §10.3`）
        // 自动夜间：跟系统外观走
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncAutoNight() }
        })
        syncAutoNight()
        installMouseNavigation()
    }

    /// 鼠标侧键当导航（2026-11-24 用户要求）：后退键（按键编号 3）/ 前进键（4）= 菜单「返回上一位置 / 前往下一位置」（⌘[ ⌘]）。
    /// 网页标签里先走网页自己的历史，走到头再走窗口的历史（同浏览器的习惯）。
    /// 一个窗口一个窗格：只接落在本窗口里的（侧栏、Inspector 上按也算），开着表单 / 弹窗时不接。
    private func installMouseNavigation() {
        mouseNavMonitor = NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown) { [weak self] event in
            guard event.buttonNumber == 3 || event.buttonNumber == 4 else { return event }
            guard let self, let win = self.view.window, event.window === win, win.attachedSheet == nil else { return event }
            self.navigate(back: event.buttonNumber == 3)
            return nil
        }
    }

    /// 返回 / 前进（菜单 ⌘[ ⌘]、工具栏「返回」、鼠标侧键共用）：网页标签里先走网页自己的历史，走到头再走窗口的历史（同浏览器的习惯）。
    func navigate(back: Bool) {
        if let wv = webView, !wv.isHidden, wv.navigateHistory(back: back) { return }
        if back { tabs.goBack() } else { tabs.goForward() }
    }

    /// 眼下的网页标签里网页自己还能不能后退（工具栏「返回」的启用状态）。
    var webCanGoBack: Bool { webView.map { !$0.isHidden && $0.canGoBack } ?? false }

    /// 眼下显示着的网页（藏起来留着的不算）：查找走它自己的系统查找栏。
    var visibleWebView: WebDocView? { webView.flatMap { $0.isHidden ? nil : $0 } }

    /// 本窗格画的会话与标签（一个窗口一个标签、一个会话，建好就不换）：各订一次。
    private func bindSession() {
        let s = session
        s.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.queueRefresh() }
            .store(in: &bag)
        tab.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.queueRefresh() }
            .store(in: &bag)
        s.$searchQuery
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak s] _ in s?.scheduleSearch() }
            .store(in: &bag)
    }

    private func syncAutoNight() { NightMode.followSystemIfAsked() }

    /// 平板跟随「时间戳插值」（true）还是纯低通（false）；设置页「延迟处理」绑同一个键与默认值。
    nonisolated static let scrollInterpKey = "scrollInterp"
    nonisolated static let scrollInterpDefault = true

    /// 会话每次变化都会来（滚动时当前页也在变）：合并到下一拍只刷一次，且刷新本身只改真的变了的东西。
    /// 后台标签收到全 App 一份的变化时攒着（`NATIVE-TABS-PLAN.md §10.3`）。
    private var refreshDeferred = false

    /// 全 App 一份的变化（`AppModel` / 偏好 / 滚动条样式）：本窗口不是它那组里正显示着的标签就先不刷，切过来时补。
    private func queueRefreshIfFront() {
        guard view.window?.isSelectedTab != false else { refreshDeferred = true; return }
        queueRefresh()
    }

    /// 切到这个标签、窗口画出来之前（`ReaderWindowController.tabWillShow`）：攒下的刷新补一次。
    func prepareToShow() {
        guard refreshDeferred else { return }
        refreshDeferred = false
        refresh()
    }

    func queueRefresh() { refresher.request() }

    // MARK: 刷新

    func refresh() {
        Probe.hit(.paneRefresh)   // 阅读窗格整体刷新一次（自测：平板写字时不该每个笔点都来）
        let s = session
        // 整页内容（习题 / 日程 / 网页 / 图片 / Markdown 笔记）：不是标签要的那一个就拆，没有就建，还是那一个就跟上
        syncPage()
        // 🔴 **不能在这里早退**——后面还有查找条 / 角标 / 浮层要刷，早退一次就是一个
        // 「开了笔记之后它们不更新」的 bug（当年是底部标签栏，2026-11-28 已删）。
        if page != nil || s.isBoard || tab.boardID != nil {
            // 整页内容、画板笔记（v16，整个窗格就是那张纸，`syncScratchPad` 装）：没有阅读区，也不要占位提示
            readerView?.removeFromSuperview(); readerView = nil
            placeholder.isHidden = true
        } else {
            readerPart(s)
        }
        syncScratchPad()
        finishRefresh(s)
    }

    /// 当前的网页视图离场：它的标签还开着同一份网页就藏起来留着，否则拆掉。
    func parkWebView() {
        guard let v = webView else { return }
        page = nil
        let owner = webViewTab
        webViewTab = nil
        // 藏起来的网页别还拿着键盘焦点（按键会进看不见的页面）
        if let win = view.window, let r = win.firstResponder as? NSView, r.isDescendant(of: v) { win.makeFirstResponder(nil) }
        if let owner, tab.id == owner, tab.webDocID == v.webId {
            parkedWebViews[owner]?.removeFromSuperview()
            v.isHidden = true
            v.isParked = true
            parkedWebViews[owner] = v
        } else {
            v.removeFromSuperview()
        }
    }

    /// 标签关了、或那个标签换成了别的内容：留着的网页视图拆掉（每份 `WKWebView` 有自己的网页进程，别攒着）。
    func pruneParkedWebViews() {
        guard !parkedWebViews.isEmpty else { return }
        for (id, v) in parkedWebViews where !(tab.id == id && tab.webDocID == v.webId) {
            v.removeFromSuperview()
            parkedWebViews[id] = nil
        }
    }

    /// 习题的「到 PDF 原页」（与平板那条共用 `AppDelegate.showExerciseSource`）。
    func openExerciseSource(_ e: Exercise) {
        AppDelegate.shared?.showExerciseSource(e, in: workspace)
    }

    /// 服务器工作区里下载失败的那一本（占位页显示错误）。正在下的进度看 `ServerSyncCoordinator.downloads`——
    /// 侧栏右键下载与这里的按钮是同一趟，那一行和这一页显示同一个进度；下完了由 `.pdfDownloaded` 事件重新载入。
    private var serverDownloadError: (docId: String, message: String)?
    /// 占位页上一次显示的进度（下载进度每变一个百分点发一次，只有当前标签那本变了才刷新）。
    private var shownDownload: Double?

    private func downloadFromServer(_ doc: LibDocument) {
        serverDownloadError = nil
        let ws = workspace
        Task { @MainActor [weak self] in
            do {
                try await ServerSyncCoordinator.shared.downloadPDF(ws, documentId: doc.id)
            } catch {
                guard let self else { return }
                self.serverDownloadError = (doc.id, error.localizedDescription)
                self.refresh()
            }
        }
    }

    /// 阅读区本体（有 PDF 就建 / 复用 `ReaderView`，没有就是占位）。
    private func readerPart(_ s: DocSession) {
        // 阅读区：会话 / 显示身份（扫描页对齐一切换就变）/ PDF 变了才重建
        if s.pdf != nil {
            let key = s.displayKey.isEmpty ? "untitled" : s.displayKey
            if readerView == nil || readerView?.session !== s || readerView?.docKey != key {
                readerView?.removeFromSuperview()
                let r = ReaderView(session: s, app: app, workspace: workspace, docKey: key)
                r.onDropFiles = { [weak self] urls in self?.onIngest(urls) }
                r.onOpenLink = { [weak self] t in self?.openLink(t) }
                view.addSubview(r, positioned: .below, relativeTo: placeholder)
                readerView = r
                view.needsLayout = true
            }
            placeholder.isHidden = true
        } else {
            readerView?.removeFromSuperview()
            readerView = nil
            placeholder.isHidden = false
            if let doc = tab.missingDoc, workspace.isServerWorkspace {
                // 服务器工作区：本机没这本的文件 = 还没下载（大 PDF 等点开再下，`SERVER-MODE-PLAN.md §4.1`）
                let progress = ServerSyncCoordinator.shared.downloadProgress(workspace, documentId: doc.id)
                let detail = progress.map { String(format: L("Downloading from the server… %d%%"), Int($0 * 100)) }
                    ?? (serverDownloadError?.docId == doc.id ? serverDownloadError?.message : nil)
                    ?? String(format: L("“%@” is on the server. Download it to read it on this Mac."), doc.title)
                placeholder.set(symbol: "icloud.and.arrow.down", title: L("Not Downloaded Yet"), detail: detail,
                                button: progress == nil ? L("Download from Server") : nil) { [weak self] in
                    self?.downloadFromServer(doc)
                }
            } else if let doc = tab.missingDoc {
                placeholder.set(symbol: "questionmark.folder", title: L("File Not Found"),
                                detail: String(format: L("All known paths for “%@” are unavailable. Re-link the file to continue."), doc.title),
                                button: L("Re-link File…")) { [weak self] in self?.onRelocate(doc) }
            } else {
                placeholder.set(symbol: "doc.richtext", title: L("No Document"), detail: L("Open a PDF to start reading."))
            }
        }
    }

    /// 阅读区 / 笔记区之外的那一堆（笔架 / 查找条 / 角标…），两种内容都要跑。
    private func finishRefresh(_ s: DocSession) {
        // 画板上也要笔架（落墨 / 橡皮 / 框选全靠它切）；习题标签开着草稿纸时笔架对着那道题的草稿纸
        let rackSession = exView?.scratchSession ?? ((readerView != nil || s.isBoard) ? s : nil)
        if let rs = rackSession {
            if let rack = penRack {
                rack.bind(rs)
            } else {
                let rack = PenRackNSView(app: app, session: rs)
                view.addSubview(rack, positioned: .below, relativeTo: floating)
                penRack = rack
            }
        } else if let rack = penRack {
            rack.removeFromSuperview()
            penRack = nil
        }
        if let r = readerView {
            r.isActiveWindow = chrome.isKeyWindow   // 「算不算前台窗口」只认窗口外壳这一个输入（自测也只改它）
            r.interpEnabled = UserDefaults.standard.object(forKey: Self.scrollInterpKey) as? Bool ?? Self.scrollInterpDefault
        }

        // 查找栏 / 角标
        let query = searchQuery
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        syncFindBar()
        if mdView == nil {
            findBar.update(query: s.searchQuery, searching: s.isSearching, currentIndex: s.currentMatchIndex,
                           matchCount: s.searchMatches.count)
        }
        // 搜索结果浮窗只给 PDF（Markdown 笔记的查找由编辑器自己管）
        let pdfSearch = mdView == nil && readerView != nil
        findBar.setListToggle(available: pdfSearch, on: searchCard.isOpen)
        searchCard.bind(s)
        searchCard.active = searching && pdfSearch
        searchCard.suppressed = s.openPadID != nil
        if tab.isHashing {
            badge.set(symbol: "clock", text: L("Indexing…"))
            badge.isHidden = false
        } else if let p = tab.scanAlignProgress, s.pdf != nil {
            badge.set(symbol: "text.alignleft", text: String(format: L("Aligning scanned pages… %d/%d"), p.done, p.total))
            badge.isHidden = false
        } else {
            badge.isHidden = true
        }

        // 参考窗 / 跳转历史：草稿纸开着时隐去（它盖满阅读区）
        jumpCard.bind(s)
        jumpCard.suppressed = s.openPadID != nil
        refCard.suppressed = s.openPadID != nil
        refCard.sync()
        syncBookmarkSheet()
        syncAlerts()
        layoutChrome()
    }

    /// 草稿纸：换一张 = 全新视口（新建一个视图）；开 / 关淡入淡出 0.16s。
    private func syncScratchPad() {
        let s = session
        let want = (readerView != nil || s.isBoard) ? s.openPadID : nil
        // 画板没有阅读区，身份键另起（切来切去同一篇不重建）
        let key = s.board.map { BoardNote.rowPrefix + $0.id.uuidString } ?? readerView?.docKey ?? ""
        // 阅读区重建过（换了显示身份）也要重建：新阅读区是插在最底下那一层之上的，旧纸会被它盖住
        if let cur = scratchPad, cur.padID == want, cur.session === s, cur.docKey == key { return }
        // 不淡入淡出（用户 2026-11-28：「移除 0.16 秒的淡入」）：旧纸直接摘、新纸直接出现
        if let old = scratchPad {
            scratchPad = nil
            old.removeFromSuperview()
        }
        guard let id = want, readerView != nil || s.isBoard else { return }
        let v = ScratchPadNSView(app: app, session: s, padID: id, docKey: key)
        v.workspace = workspace
        if let r = readerView {
            view.addSubview(v, positioned: .above, relativeTo: r)
        } else {
            view.addSubview(v, positioned: .below, relativeTo: placeholder)
        }
        scratchPad = v
        layoutChrome()
    }

    /// 当前内容的查找状态。PDF 仍由 `DocSession` 管；Markdown 笔记由编辑器按屏幕上的 display text 管。
    var searchQuery: String { mdView?.searchQuery ?? session.searchQuery }

    func setSearchQuery(_ value: String) {
        if let mdView { mdView.setSearchQuery(value) }
        else {
            session.searchQuery = value
            session.scheduleSearch()
        }
        queueRefresh()
    }

    @objc func prevMatch() {
        if let mdView { mdView.performFind(.previousMatch) }
        else if let wv = visibleWebView { wv.performFind(.previousMatch) }
        else { session.prevMatch() }
    }
    @objc func nextMatch() {
        if let mdView { mdView.performFind(.nextMatch) }
        else if let wv = visibleWebView { wv.performFind(.nextMatch) }
        else { session.nextMatch() }
    }

    // MARK: 查找栏（⌘F，2026-12-13 用户定换成系统查找栏的样子）

    /// 当前内容的滚动视图（`FindBar` 挂在它的查找栏位上）：只有 PDF。笔记用引擎自己的系统查找栏（v0.43.0，带替换），
    /// 网页用 `WebDocView` 自己的系统查找栏（`NSTextFinder`），习题 / 日程 / 画板没有 = nil。
    private var currentFindHost: NSScrollView? { mdView == nil ? readerView?.scrollView : nil }

    /// ⌘F：打开查找栏、焦点给搜索框（已开着就只是把焦点拿回来、全选）。笔记交给编辑区的系统查找栏，网页交给网页的；当前内容不能搜就响一声。
    func showFindBar() {
        if let mdView { mdView.performFind(.showFindInterface); return }
        if let wv = visibleWebView { wv.performFind(.showFindInterface); return }
        guard currentFindHost != nil else { NSSound.beep(); return }
        findBarShown = true
        syncFindBar()
        findBar.focus()
    }

    /// 完成 / Esc：收起、清掉搜索、焦点还给内容。
    func hideFindBar() {
        findBarShown = false
        // 当场清（不走输入的 250ms 防抖：命中的高亮、结果浮窗马上收掉）
        if let mdView { mdView.setSearchQuery("") } else { session.clearSearch() }
        queueRefresh()
        syncFindBar()
        if let content = mdView ?? readerView { view.window?.makeFirstResponder(content) }
    }

    /// 查找栏跟着当前内容：换了滚动视图就从旧的上摘下来、挂到新的上；显不显示跟 `findBarShown`。
    private func syncFindBar() {
        let host = currentFindHost
        if findHost !== host {
            if let old = findHost {
                old.isFindBarVisible = false
                old.findBarView = nil
            }
            findHost = host
            if let host {
                host.findBarPosition = .aboveContent
                host.findBarView = findBar
            }
        }
        if let host, host.isFindBarVisible != findBarShown {
            host.isFindBarVisible = findBarShown
            readerView?.applyInsets()   // 开着查找栏时阅读区不留顶部空白，栏紧贴工具栏（`ReaderView.applyInsets`）
            view.needsLayout = true     // 浮层跟着让开 / 收回（`layoutChrome`）
        }
    }

    /// 查找栏上那枚按钮 / 编辑菜单「搜索结果列表」（⌥⌘F）。打开时还没在搜，就顺手打开查找栏。
    /// 笔记没有结果浮窗：⌥⌘F 在笔记里是系统查找栏的「查找和替换」（同文本编辑），菜单项的名字跟着换（窗口那边校验时）。
    @objc func toggleSearchResultsList() {
        if let mdView { mdView.performFind(.showReplaceInterface); return }
        if visibleWebView != nil { NSSound.beep(); return }   // 网页只有查找栏（菜单项也灰着）
        searchCard.toggle()
        if searchCard.isOpen, mdView == nil,
           searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            showFindBar()
        }
    }

    // MARK: 布局

    /// 浮层摆在安全区里（让开侧栏 / 工具栏）；阅读区与空白提示铺满。
    /// 工具栏盖住窗格顶部多高。直接按窗口的 `contentLayoutRect`（工具栏以下的可用区）算，不单靠 `safeAreaInsets`：
    /// 分栏中间这一格的安全区顶边并不总是带上工具栏高度（AI 面板顶到工具栏底下、按钮点不着，2026-09-19 用户报）。
    private var toolbarInset: CGFloat {
        guard let win = view.window, view.superview != nil else { return view.safeAreaInsets.top }
        let usable = view.convert(win.contentLayoutRect, from: nil)   // 窗口坐标 → 本视图（翻转）坐标
        return max(view.safeAreaInsets.top, max(0, usable.minY))
    }

    private func layoutChrome() {
        let b = view.bounds
        let top = toolbarInset
        readerView?.frame = b
        // 阅读区外框铺到工具栏底下（页面滚上去从玻璃后面透过去），顶部内边距交给它自己让开工具栏那段高度。
        // 🔴 这一行 2026-09-19 删内置 AI 面板时被误删，后果是第一页整段压在工具栏底下（2026-09-20 用户报）。
        readerView?.topInset = top
        var si = view.safeAreaInsets
        si.top = top
        let safe = NSRect(x: si.left, y: si.top, width: max(0, b.width - si.left - si.right),
                          height: max(0, b.height - si.top - si.bottom))
        placeholder.frame = safe
        // 浮层（搜索结果 / 跳转历史 / 参考窗）让开 ⌘F 查找栏：原来摆在工具栏下沿，和查找栏叠在一起（2026-12-13 用户报）
        let bar = readerView?.findBarInset ?? 0
        floating.frame = NSRect(x: safe.minX, y: safe.minY + bar, width: safe.width, height: max(0, safe.height - bar))
        if let p = page {
            p.frame = NSRect(x: si.left, y: 0, width: max(0, b.width - si.left - si.right), height: b.height)
            p.topInset = si.top
        }
        if let pad = scratchPad {
            pad.frame = NSRect(x: 0, y: 0, width: max(0, b.width - si.right), height: b.height)
            pad.topInset = si.top
        }
        if let ex = exView, let f = ex.scratchFrame {
            // 习题标签：笔架摆在草稿纸那一块上（它的顶边就是分隔线，不用再让工具栏）
            penRack?.place(viewport: ex.convert(f, to: view), topInset: 0)
        } else {
            penRack?.place(viewport: NSRect(x: si.left, y: 0, width: max(0, b.width - si.left - si.right), height: b.height),
                           topInset: si.top)
        }
        if !badge.isHidden {
            let s = badge.fittingSize
            let y = safe.minY + 8 + bar
            badge.frame = NSRect(x: safe.midX - s.width / 2, y: y, width: s.width, height: s.height)
        }
    }

    // MARK: 书签命名框（⌘D / 右键 / Inspector 目录页的 + 三条入口都只写 `session.bookmarkDraft`）

    private func syncBookmarkSheet() {
        let s = session
        if let draft = s.bookmarkDraft {
            guard bookmarkSheet == nil, let win = view.window else { return }
            let vc = BookmarkNameSheetController(
                draft: draft,
                onSave: { [weak s] title in s?.commitBookmarkDraft(title: title) },
                onCancel: { [weak s] in s?.bookmarkDraft = nil })
            let sheet = NSWindow(contentViewController: vc)
            bookmarkSheet = sheet
            win.beginSheet(sheet)
        } else if let sheet = bookmarkSheet {
            bookmarkSheet = nil
            view.window?.endSheet(sheet)
        }
    }

    // MARK: 打开链接（笔记 / 日程 / 批注气泡里点的）

    /// 指向本工作区的链接：笔记在本窗口的标签里开，书 / 书页 / 批注走 `DeepLinkRouter.open`（`KNOWLEDGE-LINKS-PLAN.md`）。
    func openLink(_ t: LinkTarget) {
        if case .note(let ref) = t { tabs.openMarkdown(ref) } else { DeepLinkRouter.open(t, in: workspace) }
    }

    // MARK: 跳转到指定页（⌃G）

    /// 弹一张系统提示框问页码，回车 / 「跳转」即跳（`session.jump`，与点目录、点缩略图同一条路，
    /// 所以进得了跳转历史、⌘[ 回得来）。没开 PDF（空标签 / Markdown 笔记）时什么都不做——
    /// 菜单项那边也会灰掉（`MainMenu.validateMenuItem`）。
    func promptGotoPage() {
        guard !gotoPageShowing, let pdf = session.pdf, pdf.pageCount > 0, let win = view.window else { return }
        let total = pdf.pageCount
        let current = min(max(0, session.currentPageIndex), total - 1)
        gotoPageShowing = true

        let a = NSAlert()
        a.messageText = L("Go to Page")
        a.informativeText = String(format: L("Enter a page number between 1 and %d."), total)
        let go = a.addButton(withTitle: L("Go"))
        a.addButton(withTitle: L("Cancel"))
        let field = NSTextField(string: "\(current + 1)")
        field.frame = NSRect(x: 0, y: 0, width: 200, height: 24)
        field.alignment = .left
        // 回车 = 按「跳转」（NSAlert 的 accessory 里不接这一下的话，回车会先被输入框吃掉）
        field.target = go
        field.action = #selector(NSButton.performClick(_:))
        a.accessoryView = field
        a.window.initialFirstResponder = field

        a.beginSheetModal(for: win) { [weak self] resp in
            guard let self else { return }
            self.gotoPageShowing = false
            guard resp == .alertFirstButtonReturn else { return }
            // 输进来的是人用的页码（1 起），会话内部 0 起；超出范围就夹到两端，不报错也不静默跳过
            let typed = field.stringValue.trimmingCharacters(in: .whitespaces)
            guard let n = Int(typed) else { return }
            let idx = min(max(0, n - 1), total - 1)
            // 仍是这篇、这个标签才跳（弹着的时候可能已经切走了）
            guard self.session.pdf === pdf else { return }
            self.session.jump(page: idx, frac: 0, kind: .list,
                              label: String(format: L("Page %d"), idx + 1))
        }
        // 预填当前页码并全选：直接打数字就是覆盖，不用先清空。
        // 推到下一拍——`beginSheetModal` 返回时表单还没上屏，字段编辑器（`currentEditor`）此刻多半还不存在。
        DispatchQueue.main.async { field.currentEditor()?.selectAll(nil) }
    }

    // MARK: 确认弹窗（文件已变化 / 扫描页对齐）

    private func syncAlerts() {
        guard !alertShowing, let win = view.window else { return }
        let t = tab
        if let m = t.hashMismatch {
            alertShowing = true
            let a = NSAlert()
            a.messageText = L("File Changed")
            a.informativeText = String(format: L("The file “%@” was replaced on disk and no longer matches the version in your library. Link it as a new version of this document? (Notes are kept either way.)"),
                                       (m.path as NSString).lastPathComponent)
            a.addButton(withTitle: L("Link as New Version"))
            a.addButton(withTitle: L("Open Anyway"))
            a.beginSheetModal(for: win) { [weak self, weak t] resp in
                self?.alertShowing = false
                guard let t else { return }
                if resp == .alertFirstButtonReturn { t.linkAsNewVersion(m) } else { t.openAnyway(m) }
            }
        } else if let c = t.scanAlignConfirm {
            alertShowing = true
            let a = NSAlert()
            a.messageText = L("Align Scanned Pages")
            var parts: [String] = []
            if c.notes > 0 {
                parts.append(String(format: L("This document has %d annotations. They will not move with the pages and may end up out of place."), c.notes))
            }
            if c.ocrPages > 0 {
                parts.append(String(format: L("Text recognition results for %d pages will be cleared and need to be recognized again."), c.ocrPages))
            }
            if c.needsMeasure { parts.append(L("The whole document will be analyzed first, which may take a few seconds.")) }
            a.informativeText = parts.joined(separator: "\n\n")
            a.addButton(withTitle: c.turnOn ? L("Align Pages") : L("Turn Off Alignment"))
            a.addButton(withTitle: L("Cancel"))
            a.beginSheetModal(for: win) { [weak self, weak t] resp in
                self?.alertShowing = false
                guard let t else { return }
                if resp == .alertFirstButtonReturn { t.applyScanAlign(c) } else { t.scanAlignConfirm = nil }
            }
        }
    }

    deinit {
        for o in observers {
            NotificationCenter.default.removeObserver(o)
            DistributedNotificationCenter.default().removeObserver(o)
        }
        if let m = mouseNavMonitor { NSEvent.removeMonitor(m) }
    }
}

/// 窗格的根视图：拖进来的文件（PDF）交给窗口层入库；尺寸变了通知控制器重摆浮层。
final class ReaderPaneRootView: NSView {
    var onDrop: ([URL]) -> Void = { _ in }
    var onLayout: () -> Void = {}

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func layout() {
        super.layout()
        onLayout()
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                         options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        guard !urls.isEmpty else { return false }
        onDrop(urls)
        return true
    }
}

// MARK: - 自测（`Sources/SelfTest/`）
extension ReaderPaneController {
    #if DEBUG
    /// 画板 / 草稿纸视图（自测平移它）。
    var selfTestScratchPad: ScratchPadNSView? { scratchPad }
    #endif
}
