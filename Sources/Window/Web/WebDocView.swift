import AppKit
import Combine
import UniCore
import WebKit
import UniStore

/// 网页标签在阅读窗格里的样子（`docs/WEB-DOC-PLAN.md §3`）：顶上一条（后退 / 前进 · 回到首页 · 重新载入 · 标题 · 在浏览器中打开），
/// 下面整块是 `WKWebView`。文件经自定义协议 `unireader-web://<网页 id>/<路径>` 从工作区的 `Web/` 里读，**不开端口**；
/// 每份网页的 id 当主机名，所以各份网页是不同的源（`localStorage` 互不串）。
///
/// 页面里有 `window.unireader`（`WebBridgeScript`）：存进工作区的数据随同步走；别处改了会收到 `unireader:change`。
///
/// 沉浸（2026-11-28）：网页铺满整块，伸到工具栏和顶上那一条后面，靠 `obscuredContentInsets` 让出版面。
/// macOS 26 的 `WKWebView` 设了顶部内边距会自己挂一层系统边缘效果（`NSScrollPocket`，离屏实测），和 PDF 阅读区同一种模糊；
/// 所以顶上那一条**不要再垫不透明的底**，按钮直接浮在这层模糊上；模糊层的颜色由 `underPageBackgroundColor` 定（见 init）。
@MainActor
final class WebDocView: NSView, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandlerWithReply {
    static let scheme = "unireader-web"

    let webId: String
    private let workspace: WorkspaceManager
    /// 头一回载入停在哪一页（MCP `open_web_page` 带了路径 / 锚点、标签当时还没这份视图）；nil = 回到上次看到的那一页。
    private var start: WebTarget?
    /// 顶部让开工具栏的高度（窗格设）。
    var topInset: CGFloat = 0 { didSet { if topInset != oldValue { needsLayout = true } } }

    /// 网页独有的悬浮工具条：首页 / 刷新 / 在浏览器中打开（2026-11-28 顶上那一条去掉后挪到这里）。
    private let tools = WebToolCapsule()
    /// 页面标题变了（报给标签，工具栏的窗口标题用 HTML 标题，`ReaderWindowController.refreshTitle`）。
    var onPageTitle: ((String) -> Void)?
    private let notice = NSTextField(wrappingLabelWithString: "")
    private let web: WKWebView
    /// ⌘F 查找（2026-12-15 用户要）：系统查找栏。客户端就是 `WKWebView`（SDK 头里公开实现了 `NSTextFinderClient`，
    /// macOS 10.15.4 起）；本视图当查找栏的容器（`NSTextFinderBarContainer`，见文件末），栏摆在工具栏下面，网页让出的版面跟着加高。
    private let finder = NSTextFinder()
    /// 查找栏（系统给、系统改高度；容器协议的两项）。
    var findBarView: NSView? {
        didSet {
            guard findBarView !== oldValue else { return }
            oldValue?.removeFromSuperview()
            syncFindBar()
        }
    }
    var isFindBarVisible = false { didSet { if isFindBarVisible != oldValue { syncFindBar() } } }
    private let handler: WebDocSchemeHandler
    private var observations: [NSKeyValueObservation] = []
    private var events: AnyCancellable?
    /// 清单变了（重新导入 / 同步拉到新版）时整页重新载入；记下上次装的那份。
    private var loadedManifest = ""
    /// 下一次页面来问时要不要把记下的位置交出去滚回去（打开 / 重新载入时置上，交一次就落下）。
    /// 到页面来问时才读记忆：重新载入前最后那一下滚动在旧页面卸下时（`pagehide`）才报上来，排在新页面的询问之前。
    fileprivate var restorePending = false
    /// 标签切走时窗格把它藏起来留着（`ReaderPaneController.parkedWebViews`）。藏着时不往页面推变动通知：
    /// 页面收到「习题有变」会把做题记录整个重查一遍，在习题页每答一题后台就卡一下。攒着，显示出来时各推一次。
    var isParked = false {
        didSet {
            guard !isParked, oldValue else { return }
            for js in pendingEvents { web.evaluateJavaScript(js) }
            pendingEvents.removeAll()
        }
    }
    private var pendingEvents: [String] = []

    /// 往页面推一条变动通知；藏着时先攒下（同一条只留一次）。
    private func dispatchEvent(_ js: String) {
        if isParked {
            if !pendingEvents.contains(js) { pendingEvents.append(js) }
        } else {
            web.evaluateJavaScript(js)
        }
    }

    init(webId: String, workspace: WorkspaceManager, start: WebTarget? = nil) {
        self.webId = webId
        self.workspace = workspace
        self.start = start
        handler = WebDocSchemeHandler(workspace: workspace)
        let cfg = WKWebViewConfiguration()
        cfg.setURLSchemeHandler(handler, forURLScheme: Self.scheme)
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = false
        cfg.mediaTypesRequiringUserActionForPlayback = []
        let title = workspace.webDoc(id: webId)?.title ?? ""
        let script = WKUserScript(source: WebBridgeScript.source(webId: webId, title: title, transport: .webkit),
                                  injectionTime: .atDocumentStart, forMainFrameOnly: false)
        cfg.userContentController.addUserScript(script)
        // 记住滚动位置：放在隔离的脚本环境（`.defaultClient`）里，页面自己的脚本看不到、也改不了它
        let scroll = WKUserScript(source: WebBridgeScript.scrollSource(
            post: "function (o) { o.op = 'save'; window.webkit.messageHandlers.\(Self.scrollHandler).postMessage(o); }",
            ask: "function () { return window.webkit.messageHandlers.\(Self.scrollHandler).postMessage({ op: 'target' }); }"),
            injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient)
        cfg.userContentController.addUserScript(scroll)
        web = WKWebView(frame: .zero, configuration: cfg)
        super.init(frame: .zero)
        // 消息处理挂一个弱引用的中转：`WKUserContentController` 强持有处理者，直接挂 self 会循环引用
        cfg.userContentController.addScriptMessageHandler(WeakScriptHandler(self), contentWorld: .page, name: "unireader")
        cfg.userContentController.addScriptMessageHandler(WeakScriptHandler(self), contentWorld: .defaultClient, name: Self.scrollHandler)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.allowsMagnification = true
        web.isInspectable = true   // 课件作者可以在 Safari 的「开发」菜单里调试
        // 🔴 顶上那层模糊（WebKit 自己的 `NSScrollPocket`）取色就是这个颜色，默认 = 网页底色：白底网页会把模糊层、
        // 连带工具栏都带成浅色，深色外观下顶上那一条的字就看不见了（2026-11-28 用户报，离屏实测取色跟着它走）。
        // 钉成窗口底色（随系统深浅外观变），与 PDF 阅读区页外空白同色；网页拉过头回弹时露出的也是它。
        // 这里还没进窗口，先设一次；进窗口 / 显示出来 / 外观变了都会重设（`syncUnderPageColor`）。
        syncUnderPageColor()

        finder.client = web
        finder.findBarContainer = self
        // 🔴 不开「边打字边找」：开着时客户端是 WKWebView 的话，下一处 / 上一处既不选中也不滚过去（2026-12-15 自测
        // `webDocFindAnchor` 打点实测，关掉即好）。所以是输入后回车开始找、⌘G / ⇧⌘G 走下一处 / 上一处（系统默认）。

        tools.home.target = self
        tools.home.action = #selector(goHome)
        tools.reload.target = self
        tools.reload.action = #selector(reloadPage)
        tools.browser.target = self
        tools.browser.action = #selector(openInBrowser)
        tools.web = web
        notice.textColor = .labelColor
        notice.font = .preferredFont(forTextStyle: .callout)
        notice.alignment = .center
        notice.isHidden = true
        for v in [web, notice, tools] as [NSView] { addSubview(v) }

        observations = [
            web.observe(\.canGoBack) { [weak self] _, _ in MainActor.assumeIsolated { self?.updateNav() } },
            web.observe(\.canGoForward) { [weak self] _, _ in MainActor.assumeIsolated { self?.updateNav() } },
            web.observe(\.url) { [weak self] _, _ in MainActor.assumeIsolated { self?.updateNav() } },
            web.observe(\.title) { [weak self] _, _ in MainActor.assumeIsolated { self?.updateTitle() } },
        ]
        events = workspace.events.sink { [weak self] e in
            guard let self else { return }
            switch e {
            case .webKVChangedRemotely: self.dispatchEvent(WebBridgeScript.changeEvent)
            // 习题 / 作答有变 → 页面收到 unireader:exercises（页面自己重查；脚本那头停手才调、这里不必合并）
            case .exercisesChanged, .exerciseDoneChanged, .exerciseAttemptRecorded: self.dispatchEvent(WebBridgeScript.exercisesEvent)
            default: break
            }
        }
        updateNav()
        load()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override var isFlipped: Bool { true }

    /// 🔴 顶上模糊层的颜色要按**本视图的外观**解析成定值再交给 WebKit：直接给动态色 `.windowBackgroundColor`，
    /// WebKit 在设的那一刻按「当前绘制外观」取值——init 时还没进窗口，深色下也取成浅色，第一次打开网页
    /// 模糊层是白的、玻璃工具栏跟着变浅；外观没变所以 `viewDidChangeEffectiveAppearance` 也不来，切走再切回才好
    /// （2026-12-04 用户报）。所以进窗口、显示出来、外观变了都重新解析一遍。
    private func syncUnderPageColor() {
        var c = NSColor.windowBackgroundColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if let cg = NSColor.windowBackgroundColor.usingColorSpace(.sRGB)?.cgColor, let fixed = NSColor(cgColor: cg) { c = fixed }
        }
        web.underPageBackgroundColor = c
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncUnderPageColor()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { syncUnderPageColor() }
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        syncUnderPageColor()
    }

    /// 网页列表变了（改名 / 重新导入 / 同步拉到新版 / 文件下完了）：标题跟上，清单变了就重新载入。
    /// 窗格每次刷新都会调（很频繁）：只比内存里的列表，文件只在提示条开着时才去看。
    func refreshFromWorkspace() {
        guard let w = workspace.webDocs.first(where: { $0.id == webId }) else { return }
        updateTitle()
        updateNav()   // 首页可能换了（侧栏右键「首页」/ MCP `start_page`）
        if w.manifest != loadedManifest { load(); return }
        guard !notice.isHidden else { return }
        let missing = workspace.webDocFilesMissing(w)
        if missing == 0 { load() } else { updateNotice(missing) }
    }

    private func load() {
        guard let w = workspace.webDoc(id: webId) else {
            notice.stringValue = L("This web page is no longer in the workspace.")
            notice.isHidden = false
            needsLayout = true
            return
        }
        loadedManifest = w.manifest
        handler.invalidate()
        updateNotice(workspace.webDocFilesMissing(w))
        // 指定了就去那一页（只给锚点 = 首页里的锚点），否则回到上次看到的那一页（本机记忆，不同步）；那一页不在了就从入口开始
        let target = start
        start = nil
        let want = target.map { $0.path ?? w.entry } ?? UserDefaults.standard.string(forKey: Self.lastPathKey(webId))
        let path = want.flatMap { p in w.entries.contains { $0.p == p } ? p : nil } ?? w.entry
        guard let url = Self.url(webId: webId, path: path, anchor: target?.anchor) else { return }
        // 连同那一页里滚到的位置（页面加载好后来问；记的不是这一页时页面自己会认出来不滚）。
        // 带了锚点就停在锚点上（WebKit 自己滚过去，内容晚到撑高时也守着它），不再拽回记下的位置
        restorePending = target?.anchor == nil
        web.load(URLRequest(url: url))
    }

    private func updateNotice(_ missing: Int) {
        notice.isHidden = missing == 0
        notice.stringValue = missing == 0 ? ""
            : String(format: L("%d file(s) of this web page are not on this device yet. They are downloaded when the workspace syncs."), missing)
        needsLayout = true
    }

    /// [anchor] = 页内锚点（元素的 `id` / `<a name>`，不带 `#`）。
    static func url(webId: String, path: String, anchor: String? = nil) -> URL? {
        var c = URLComponents()
        c.scheme = scheme
        c.host = webId.lowercased()
        c.path = "/" + path
        if let anchor, !anchor.isEmpty { c.fragment = anchor }
        return c.url
    }

    private static func lastPathKey(_ id: String) -> String { "web.lastPath." + id.uppercased() }
    /// 上次滚到哪（本机记忆，不同步）：`{ p: 页面的 location.pathname, x, y, s?, sx?, sy? }`，见 `WebBridgeScript.scrollSource`。
    fileprivate static func scrollKey(_ id: String) -> String { "web.scroll." + id.uppercased() }
    private static let scrollHandler = "unireaderScroll"

    /// 跳到这份网页里的某一页 / 某个锚点（MCP `open_web_page` 带了路径或锚点、视图已经在了，`ReaderPaneController.navigateWeb`）。
    /// 只给锚点 = 首页里的锚点。同一页只差锚点时 WebKit 走页内跳转（不重新载入）。
    func navigate(to target: WebTarget) {
        guard let path = target.path ?? workspace.webDoc(id: webId)?.entry,
              let url = Self.url(webId: webId, path: path, anchor: target.anchor) else { return }
        web.load(URLRequest(url: url))
    }

    /// 编辑菜单的查找几项（⌘F / ⌘G / ⇧⌘G，`ReaderPaneController.showFindBar` 等）交给系统查找栏。
    func performFind(_ action: NSTextFinder.Action) {
        finder.performAction(action)
    }

    private func updateNav() {
        let notHome = !isOnStartPage
        if tools.home.isEnabled != notHome { tools.home.isEnabled = notHome }
    }

    /// 网页自己还能不能后退（工具栏「返回」的启用状态，`ReaderPaneController.webCanGoBack`）。
    var canGoBack: Bool { web.canGoBack }

    /// 眼下是不是就在首页（同一个文件；页内 `#锚点` 不算离开；`/`、`chapter/` 这种目录地址按它的 index 认）。
    /// 还没载入 / 载入的不是本网页 = 不是。导航时会调几次：只看内存里的列表，不查库、不解清单。
    private var isOnStartPage: Bool {
        guard let u = web.url, u.scheme == Self.scheme,
              let entry = workspace.webDocs.first(where: { $0.id == webId })?.entry else { return false }
        return WebAssets.resolve(u.path, in: [entry: WebAssets.Entry(p: entry, h: "", n: 0)]) != nil
    }

    /// 页面标题报给标签（工具栏上显示；网页名 / 副标题由窗口那边拼）。
    /// 🔴 页面标题报给标签（工具栏大标题用它）。换页时 WebKit 会先把标题清空、新页解析到 `<title>` 才填上，
    /// 中间那一下要是也报上去，工具栏就先退成网页名、副标题消失，再换回来——大标题 / 副标题闪一下（2026-12-04 用户报）。
    /// 所以加载中的空标题不报；拿到的标题按页记下来（`rememberedTitle`），下次打开在页面报上来之前先用它。
    private func updateTitle() {
        let t = (web.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty, web.isLoading { return }
        if !t.isEmpty, let u = web.url, u.scheme == Self.scheme {
            Self.rememberTitle(t, webId: webId, path: String(u.path.drop(while: { $0 == "/" })))
        }
        onPageTitle?(t)
    }

    private static func titlesKey(_ id: String) -> String { "web.titles." + id.uppercased() }

    /// 这份网页在本机记着的东西（上次停在哪页、滚到哪、各页标题）的 UserDefaults 键。
    static func rememberedKeys(webId: String) -> [String] { [lastPathKey(webId), scrollKey(webId), titlesKey(webId)] }

    /// 网页删掉了：本机记着的那几样一并清掉（原来每份网页留 3 个键、删了也不清，清理方案 P0-27）。
    static func forgetRememberedState(webId: String) {
        for k in rememberedKeys(webId: webId) { UserDefaults.standard.removeObject(forKey: k) }
    }

    /// 下次打开这份网页时会停在哪一页（本机记忆；没有 = 首页）。
    static func lastPath(webId: String) -> String? { UserDefaults.standard.string(forKey: lastPathKey(webId)) }

    /// 这一页上次显示过的 HTML 标题（本机记忆，不同步）：标签刚开、页面还没报标题时，工具栏先用它，
    /// 免得先显示网页名、等页面载入后再换成页面标题。
    static func rememberedTitle(webId: String, path: String) -> String? {
        (UserDefaults.standard.dictionary(forKey: titlesKey(webId)) as? [String: String])?[path]
    }

    private static func rememberTitle(_ title: String, webId: String, path: String) {
        let key = titlesKey(webId)
        var d = (UserDefaults.standard.dictionary(forKey: key) as? [String: String]) ?? [:]
        guard d[path] != title else { return }
        if d.count >= 300 { d.removeAll() }   // 只是个提示用的缓存，攒多了整个清掉重记
        d[path] = title
        UserDefaults.standard.set(d, forKey: key)
    }

    /// 返回 / 前进（`ReaderPaneController.navigate`：菜单 ⌘[ ⌘]、工具栏「返回」、鼠标侧键）：网页自己还能后退 / 前进就走一步，
    /// 返回 true；走不了返回 false，由窗口的历史接着走。网页顶上原来那对后退 / 前进 2026-11-28 去掉了，统一用这里。
    func navigateHistory(back: Bool) -> Bool {
        if back, web.canGoBack { web.goBack(); return true }
        if !back, web.canGoForward { web.goForward(); return true }
        return false
    }

    @objc private func reloadPage() { web.reload() }

    /// 回到首页：课件的子页面不一定有回首页的链接，重新打开时又停在上次那一页（后退历史是空的），没有这个键就回不去。
    /// 走普通导航（进后退历史），点后退还能回到刚才那页。
    @objc private func goHome() {
        guard let w = workspace.webDoc(id: webId), let url = Self.url(webId: webId, path: w.entry) else { return }
        web.load(URLRequest(url: url))
    }

    @objc private func openInBrowser() {
        // 浏览器里也打开眼下这一页（不是入口）
        let path = web.url.flatMap { $0.scheme == Self.scheme ? String($0.path.drop(while: { $0 == "/" })) : nil }
        do {
            try WebDocLocalServer.shared.open(webId: webId, workspace: workspace, path: path)
        } catch {
            let a = NSAlert()
            a.messageText = L("Could not open the web page in the browser.")
            a.informativeText = error.localizedDescription
            Alerts.present(a, in: window)
        }
    }

    override func layout() {
        super.layout()
        let b = bounds
        var top = topInset
        if isFindBarVisible, let bar = findBarView {
            // 查找栏紧贴工具栏下沿（同 PDF / 笔记），也算在让出的版面里
            bar.frame = NSRect(x: 0, y: top, width: b.width, height: bar.frame.height)
            top = bar.frame.maxY
        }
        if !notice.isHidden {
            // 提示条也算在让出的版面里（同在边缘效果下面），网页内容从它下面开始
            let h = notice.sizeThatFits(NSSize(width: max(0, b.width - 32), height: .greatestFiniteMagnitude)).height
            notice.frame = NSRect(x: 16, y: top + 4, width: max(0, b.width - 32), height: h)
            top = notice.frame.maxY + 8
        }
        if web.frame != b { web.frame = b }
        tools.place(in: b, top: top)
        let insets = NSEdgeInsets(top: top, left: 0, bottom: 0, right: 0)
        let cur = web.obscuredContentInsets
        if cur.top != insets.top || cur.bottom != insets.bottom || cur.left != 0 || cur.right != 0 {
            web.obscuredContentInsets = insets
        }
    }

    // MARK: - 导航

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        // 重新载入（顶上的按钮 / 右键菜单 / 页面自己调）也由脚本滚回去：WebKit 自己恢复时内容还没撑高（图片、公式晚到），
        // 位置被截短，连着刷新就一路往上跑；铺满的滚动容器里的位置它干脆不恢复
        if navigationAction.navigationType == .reload, navigationAction.targetFrame?.isMainFrame ?? false { restorePending = true }
        guard let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() else { decisionHandler(.allow); return }
        if scheme == Self.scheme || scheme == "about" || scheme == "data" || scheme == "blob" {
            decisionHandler(.allow)
            return
        }
        // 外面的网站 / 邮件 / 其他协议：主框架点出去的交给系统（默认浏览器），子框架里的照常载入（嵌入的视频之类）
        if navigationAction.targetFrame?.isMainFrame ?? true {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
        } else {
            decisionHandler(.allow)
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        finder.noteClientStringWillChange()   // 换了一页：查找栏记的命中作废、按新页重找
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let u = webView.url, u.scheme == Self.scheme {
            UserDefaults.standard.set(String(u.path.drop(while: { $0 == "/" })), forKey: Self.lastPathKey(webId))
        }
        updateTitle()
    }

    /// `target="_blank"` / `window.open`：本网页里的在这里开，外面的交给系统浏览器。
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            if url.scheme == Self.scheme { webView.load(URLRequest(url: url)) } else { NSWorkspace.shared.open(url) }
        }
        return nil
    }

    // MARK: - JS 弹窗（不接的话 alert / confirm / prompt 会被悄悄吞掉）

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor () -> Void) {
        let a = NSAlert()
        a.messageText = message
        a.addButton(withTitle: L("OK"))
        present(a) { _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void) {
        let a = NSAlert()
        a.messageText = message
        a.addButton(withTitle: L("OK"))
        a.addButton(withTitle: L("Cancel"))
        present(a) { completionHandler($0 == .alertFirstButtonReturn) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (String?) -> Void) {
        let a = NSAlert()
        a.messageText = prompt
        let field = NSTextField(string: defaultText ?? "")
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        a.accessoryView = field
        a.addButton(withTitle: L("OK"))
        a.addButton(withTitle: L("Cancel"))
        present(a) { completionHandler($0 == .alertFirstButtonReturn ? field.stringValue : nil) }
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor ([URL]?) -> Void) {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = parameters.allowsMultipleSelection
        p.canChooseDirectories = parameters.allowsDirectories
        p.canChooseFiles = true
        let done: (NSApplication.ModalResponse) -> Void = { completionHandler($0 == .OK ? p.urls : nil) }
        Alerts.present(p, in: window, then: done)
    }

    private func present(_ a: NSAlert, _ done: @escaping (NSApplication.ModalResponse) -> Void) {
        Alerts.present(a, in: window, then: done)
    }

    // MARK: - window.unireader

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
        // 只认自己这份网页的页面发来的（别的源 = 页面里嵌了外面的网站，不给它碰数据）
        guard message.frameInfo.securityOrigin.protocol == Self.scheme,
              message.frameInfo.securityOrigin.host.lowercased() == webId.lowercased() else {
            replyHandler(nil, "unireader is only available to the web page itself")
            return
        }
        if message.name == Self.scrollHandler {
            replyHandler(scrollMessage(message), nil)
            return
        }
        guard let body = message.body as? [String: Any], let op = body["op"] as? String else {
            replyHandler(nil, "bad request")
            return
        }
        do {
            replyHandler(try workspace.webKV(webId: webId, op: op, key: body["key"] as? String, value: body["value"] as? String), nil)
        } catch {
            replyHandler(nil, error.localizedDescription)
        }
    }
}

/// 网页里要去的地方：哪一页（nil = 首页）+ 页内锚点（nil = 页顶）。MCP `open_web_page` → 标签 → 视图。
struct WebTarget: Equatable {
    var path: String?
    var anchor: String?
}

// MARK: - 查找栏的容器（`NSTextFinderBarContainer`）

// AppKit 的这个协议没标主线程，系统查找栏只在主线程调它
extension WebDocView: @preconcurrency NSTextFinderBarContainer {
    func findBarViewDidChangeHeight() { needsLayout = true }

    /// 查找栏压暗 / 标出命中时以它为准。
    func contentView() -> NSView? { web }

    /// 显隐跟着 `isFindBarVisible`；收起时焦点在栏里就还给网页（Esc / 「完成」）。
    fileprivate func syncFindBar() {
        guard let bar = findBarView else { return }
        if isFindBarVisible {
            if bar.superview !== self { addSubview(bar, positioned: .above, relativeTo: web) }
        } else if bar.superview != nil {
            // 焦点在栏里，或系统收栏前已把它交给了窗口本身（Esc / 「完成」实测是后者）：还给网页
            let fr = window?.firstResponder
            let lost = fr === window || (fr as? NSView)?.isDescendant(of: bar) == true
            bar.removeFromSuperview()
            if lost { window?.makeFirstResponder(web) }
        }
        needsLayout = true
    }
}

extension WebDocView {
    /// 滚动位置脚本的两种消息：`save` = 存下（只认主框架）；`target` = 这次要不要滚回去（只给一次）。
    fileprivate func scrollMessage(_ message: WKScriptMessage) -> Any? {
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any] else { return nil }
        switch body["op"] as? String {
        case "save":
            if let pos = WebBridgeScript.sanitizeScroll(body) { UserDefaults.standard.set(pos, forKey: Self.scrollKey(webId)) }
            return nil
        case "target":
            guard restorePending else { return nil }
            restorePending = false
            return UserDefaults.standard.dictionary(forKey: Self.scrollKey(webId)).flatMap(WebBridgeScript.sanitizeScroll)
        default:
            return nil
        }
    }
}

/// 网页独有的悬浮工具条（2026-11-28，用户：「网页的三个按钮，可以做到 toolbar 或者悬浮工具（网页独有，类似笔工具）」）：
/// 首页 / 刷新 / 在浏览器中打开。后退 / 前进不在这里——用 App 的「返回」与 ⌘[ ⌘]（网页先走自己的历史）。
/// 不放进工具栏：工具栏随标签换按钮，切标签时整排会挪（同组标签的工具栏要保持不动）。
/// 系统玻璃胶囊（`GlassShell`，同笔架；边和阴影由系统画，决策 9），按住把手或按钮之间的空白拖动；位置按占网页区域的比例记（全局一份，各网页标签一致），
/// 没拖过时停在右上角、工具栏下面。
private final class WebToolCapsule: NSView {
    let home = NSButton()
    let reload = NSButton()
    let browser = NSButton()
    /// 滚轮转给网页（压在网页上，别把滚动吃掉）。
    weak var web: NSView?

    private let shell = GlassShell(capsule: true)
    private let grip = NSImageView()
    /// 能摆的区域（`WebDocView` 坐标，已让开工具栏 / 提示条）。
    private var area: NSRect = .zero
    private var drag: (mouse: NSPoint, origin: NSPoint)?

    private enum K { static let fx = "webToolFracX", fy = "webToolFracY", moved = "webToolMoved" }
    private static let height: CGFloat = 36
    private static let button: CGFloat = 32
    private static let gripW: CGFloat = 22
    private static let margin: CGFloat = 8
    private static var width: CGFloat { gripW + button * 3 + 6 }

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: Self.height))
        wantsLayer = true
        addSubview(shell)
        grip.image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: nil)
        grip.symbolConfiguration = .init(pointSize: 10, weight: .regular)
        grip.contentTintColor = NSColor.labelColor.withAlphaComponent(0.55)
        shell.content.addSubview(grip)
        for (b, symbol, tip) in [(home, "house", L("Go to Start Page")), (reload, "arrow.clockwise", L("Reload")),
                                 (browser, "safari", L("Open this web page in your default browser (served from this Mac only)"))] {
            b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
            b.symbolConfiguration = .init(pointSize: 14, weight: .regular)
            b.imagePosition = .imageOnly
            b.isBordered = false
            b.contentTintColor = .labelColor   // 材质底上一律主色（红线 4）
            b.toolTip = tip
            b.refusesFirstResponder = true      // 不接键盘焦点，免得一直套着焦点框
            b.focusRingType = .none
            shell.content.addSubview(b)
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func layout() {
        super.layout()
        shell.frame = bounds
        grip.frame = NSRect(x: 4, y: 0, width: Self.gripW - 4, height: Self.height)
        for (i, b) in [home, reload, browser].enumerated() {
            b.frame = NSRect(x: Self.gripW + CGFloat(i) * Self.button, y: (Self.height - Self.button) / 2,
                             width: Self.button, height: Self.button)
        }
    }

    /// 摆进 `bounds`（网页区域）里：上沿让开 `top`。
    func place(in bounds: NSRect, top: CGFloat) {
        area = NSRect(x: bounds.minX, y: top, width: bounds.width, height: max(0, bounds.height - top))
        let f = NSRect(origin: clamped(stored()), size: NSSize(width: Self.width, height: Self.height))
        if frame != f { frame = f }
    }

    /// 记下的位置（没拖过 = 右上角）。
    private func stored() -> NSPoint {
        let d = UserDefaults.standard
        guard d.bool(forKey: K.moved) else {
            return NSPoint(x: area.maxX - Self.width - Self.margin * 1.5, y: area.minY + Self.margin)
        }
        return NSPoint(x: area.minX + (d.object(forKey: K.fx) as? Double ?? 0) * area.width,
                       y: area.minY + (d.object(forKey: K.fy) as? Double ?? 0) * area.height)
    }

    private func clamped(_ p: NSPoint) -> NSPoint {
        let maxX = max(area.minX + Self.margin, area.maxX - Self.width - Self.margin)
        let maxY = max(area.minY + Self.margin, area.maxY - Self.height - Self.margin)
        return NSPoint(x: min(max(p.x, area.minX + Self.margin), maxX),
                       y: min(max(p.y, area.minY + Self.margin), maxY))
    }

    // MARK: 拖动（按钮自己接点击；把手和按钮之间的空白落到这里）

    override func mouseDown(with event: NSEvent) {
        drag = (event.locationInWindow, frame.origin)
        NSCursor.closedHand.push()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let p = event.locationInWindow
        // 窗口坐标 y 朝上，本视图的父视图是翻转的（y 朝下）
        frame.origin = clamped(NSPoint(x: drag.origin.x + p.x - drag.mouse.x, y: drag.origin.y - (p.y - drag.mouse.y)))
    }

    override func mouseUp(with event: NSEvent) {
        guard drag != nil else { return }
        drag = nil
        NSCursor.pop()
        guard area.width > 0, area.height > 0 else { return }
        let d = UserDefaults.standard
        d.set(Double((frame.minX - area.minX) / area.width), forKey: K.fx)
        d.set(Double((frame.minY - area.minY) / area.height), forKey: K.fy)
        d.set(true, forKey: K.moved)
    }

    override func resetCursorRects() {
        addSafeCursorRect(NSRect(x: 0, y: 0, width: Self.gripW, height: Self.height), cursor: .openHand)
    }

    override func scrollWheel(with event: NSEvent) { web?.scrollWheel(with: event) }
}

/// `WKUserContentController` 强持有消息处理者：中转一层弱引用，视图拆掉时不被它留着。
private final class WeakScriptHandler: NSObject, WKScriptMessageHandlerWithReply {
    weak var target: WKScriptMessageHandlerWithReply?
    init(_ t: WKScriptMessageHandlerWithReply) { target = t }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
        guard let target else { replyHandler(nil, "gone"); return }
        target.userContentController(userContentController, didReceive: message, replyHandler: replyHandler)
    }
}

/// `unireader-web://<网页 id>/<路径>` → 工作区 `Web/` 里的文件（`WebDocFiles`，支持 Range：视频要用）。
/// 读文件在后台队列；回给 WebKit 回到主线程，任务被停掉了就不回（回了会抛异常）。
final class WebDocSchemeHandler: NSObject, WKURLSchemeHandler {
    private weak var workspace: WorkspaceManager?
    private var files: [String: WebDocFiles] = [:]
    /// 还在等回答的任务（停掉的从这里拿走，读完文件时不在了就不回）。
    private var active = Set<ObjectIdentifier>()
    private let queue = DispatchQueue(label: "unireader.web-scheme", qos: .userInitiated, attributes: .concurrent)

    init(workspace: WorkspaceManager) { self.workspace = workspace }

    /// 清单变了：下次请求重新建表。
    @MainActor func invalidate() { files = [:] }

    @MainActor private func files(for host: String) -> WebDocFiles? {
        let key = host.lowercased()
        if let f = files[key] { return f }
        guard let ws = workspace, let folder = ws.folder,
              let doc = ws.webDocs.first(where: { $0.id.lowercased() == key }) ?? ws.webDoc(id: key.uppercased()) ?? ws.webDoc(id: key)
        else { return nil }
        let f = WebDocFiles(doc: doc, folder: folder)
        files[key] = f
        return f
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        MainActor.assumeIsolated {
            let req = urlSchemeTask.request
            guard let url = req.url, let host = url.host, let f = files(for: host) else {
                respond(urlSchemeTask, url: req.url, reply: WebDocFiles.Reply(status: 404, headers: [:], file: nil, range: nil,
                                                                              body: Data("Not found".utf8)), data: Data("Not found".utf8))
                return
            }
            let reply = f.reply(path: url.path, rangeHeader: req.value(forHTTPHeaderField: "Range"))
            let id = ObjectIdentifier(urlSchemeTask)
            active.insert(id)
            queue.async { [weak self] in
                let data = (try? f.body(of: reply)) ?? Data()
                DispatchQueue.main.async {
                    guard let self else { return }
                    MainActor.assumeIsolated {
                        guard self.active.remove(id) != nil else { return }
                        self.respond(urlSchemeTask, url: url, reply: reply, data: data)
                    }
                }
            }
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        MainActor.assumeIsolated { _ = active.remove(ObjectIdentifier(urlSchemeTask)) }
    }

    @MainActor private func respond(_ task: any WKURLSchemeTask, url: URL?, reply: WebDocFiles.Reply, data: Data) {
        guard let url, let resp = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                                   headerFields: reply.headers) else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        task.didReceive(resp)
        task.didReceive(data)
        task.didFinish()
    }
}

#if DEBUG
extension WebDocView {
    /// 自测：网页眼下载入的是哪一页（`/index.html` 这样）。
    var selfTestURLPath: String? { web.url?.path }
    /// 自测：在页面里跑一段异步 JS（函数体，可 `await`、`return`），取回结果；出错 = nil。
    func selfTestRun(_ body: String) async -> Any? {
        try? await web.callAsyncJavaScript(body, arguments: [:], in: nil, contentWorld: .page)
    }
    /// 自测：点工具条上的「回到首页」；首页键此刻能不能点。
    func selfTestGoHome() { goHome() }
    var selfTestHomeEnabled: Bool { tools.home.isEnabled }
    /// 自测：查找栏是不是开着、真摆在本视图里（有高度）。
    var selfTestFindBarShown: Bool {
        guard isFindBarVisible, let bar = findBarView else { return false }
        return bar.superview === self && bar.frame.height > 0
    }
    /// 自测：查找栏里的搜索框（系统给的那个）。
    var selfTestFindField: NSTextField? {
        func first(_ v: NSView) -> NSTextField? {
            if let f = v as? NSTextField, f.isEditable { return f }
            for s in v.subviews { if let f = first(s) { return f } }
            return nil
        }
        return findBarView.flatMap(first)
    }
}
#endif
