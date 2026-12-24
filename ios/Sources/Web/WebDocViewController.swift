import Combine
import UIKit
import UniCore
import UniStore
import WebKit

/// 一份网页（静态 HTML 课件，`docs/WEB-DOC-PLAN.md`）。文件从工作区里读，不联网、不开端口；页面存的进度进工作区、随同步走。
/// 地址、脚本、消息怎么答和 Mac 同一份（`WebDocPage`），这里只管 iOS 上的界面。
@MainActor
final class WebDocViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandlerWithReply {
    let webId: String
    let workspace: WorkspaceManager
    let web: WKWebView
    private let files: WebDocSchemeHandler
    private let notice = UILabel()
    /// 载入的那版清单（同步拉到新版时重新载入）。
    private var loadedManifest = ""
    /// 这次载入要不要滚回上次的位置。
    private var restore = false
    private var watch: [NSKeyValueObservation] = []
    private var bag = Set<AnyCancellable>()

    private lazy var backItem = item(L("Back"), "chevron.backward") { $0.web.goBack() }
    private lazy var forwardItem = item(L("Forward"), "chevron.forward") { $0.web.goForward() }
    private(set) lazy var homeItem = item(L("Go to Start Page"), "house") { $0.goHome() }

    init(workspace: WorkspaceManager, webId: String) {
        self.workspace = workspace
        self.webId = webId
        files = WebDocSchemeHandler(workspace: workspace)
        let cfg = WebDocPage.configuration(webId: webId, title: workspace.webDoc(id: webId)?.title ?? "", files: files)
        cfg.allowsInlineMediaPlayback = true
        web = WKWebView(frame: .zero, configuration: cfg)
        super.init(nibName: nil, bundle: nil)
        WebDocPage.listen(cfg.userContentController, self)
        title = workspace.webDoc(id: webId)?.title
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    // MARK: 界面

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.rightBarButtonItem = item(L("Find on This Page"), "magnifyingglass") { $0.web.findInteraction?.presentFindNavigator(showingReplace: false) }
        toolbarItems = [backItem, forwardItem, .flexibleSpace(), homeItem, item(L("Reload"), "arrow.clockwise") { $0.web.reload() }]
        web.navigationDelegate = self
        web.uiDelegate = self
        web.isFindInteractionEnabled = true
        web.isInspectable = true   // 课件作者可以接上 Mac 用 Safari 的「开发」菜单调试
        web.underPageBackgroundColor = .systemBackground
        notice.font = .preferredFont(forTextStyle: .footnote)
        notice.adjustsFontForContentSizeCategory = true
        notice.numberOfLines = 0
        notice.textAlignment = .center
        notice.isHidden = true
        let stack = UIStackView(arrangedSubviews: [notice, web])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.topAnchor), stack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor), stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        setContentScrollView(web.scrollView)
        watch = [web.observe(\.canGoBack) { [weak self] _, _ in MainActor.assumeIsolated { self?.updateBars() } },
                 web.observe(\.canGoForward) { [weak self] _, _ in MainActor.assumeIsolated { self?.updateBars() } },
                 web.observe(\.url) { [weak self] _, _ in MainActor.assumeIsolated { self?.updateBars() } },
                 web.observe(\.title) { [weak self] _, _ in MainActor.assumeIsolated { self?.updateBars() } }]
        workspace.$webDocs.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refresh() }.store(in: &bag)
        workspace.events.receive(on: DispatchQueue.main).sink { [weak self] e in
            switch e {
            case .webKVChangedRemotely: self?.web.evaluateJavaScript(WebBridgeScript.changeEvent)
            case .exercisesChanged, .exerciseDoneChanged, .exerciseAttemptRecorded: self?.web.evaluateJavaScript(WebBridgeScript.exercisesEvent)
            default: break
            }
        }.store(in: &bag)
        workspace.webDocWasOpened(id: webId)
        load()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(false, animated: animated)
        navigationController?.setToolbarHidden(false, animated: animated)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        navigationController?.setToolbarHidden(true, animated: animated)
    }

    private func item(_ title: String, _ symbol: String, _ f: @escaping (WebDocViewController) -> Void) -> UIBarButtonItem {
        UIBarButtonItem(title: title, image: UIImage(systemName: symbol),
                        primaryAction: UIAction(title: title, image: UIImage(systemName: symbol)) { [weak self] _ in if let self { f(self) } })
    }

    private var doc: LibWebDoc? { workspace.webDocs.first { $0.id == webId } ?? workspace.webDoc(id: webId) }

    private func updateBars() {
        backItem.isEnabled = web.canGoBack
        forwardItem.isEnabled = web.canGoForward
        // 眼下是不是就在首页（页内 `#锚点` 不算离开，`/` 这种目录地址按它的 index 认）
        let onStart = doc.map { d in
            web.url.map { $0.scheme == WebDocPage.scheme && WebAssets.resolve($0.path, in: [d.entry: .init(p: d.entry, h: "", n: 0)]) != nil } ?? false
        } ?? true
        homeItem.isEnabled = !onStart
        let page = (web.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !page.isEmpty { title = page } else if !web.isLoading { title = doc?.title }   // 换页时标题会先空一下，那一下不跟
    }

    // MARK: 载入

    private func load() {
        guard let d = workspace.webDoc(id: webId) else { showGone(); return }
        contentUnavailableConfiguration = nil
        loadedManifest = d.manifest
        files.invalidate()
        updateNotice(d)
        // 回到上次看到的那一页；那一页不在了就从首页开始
        let last = WebDocPage.lastPath(webId: webId).flatMap { p in d.entries.contains { $0.p == p } ? p : nil }
        guard let url = WebDocPage.url(webId: webId, path: last ?? d.entry) else { return }
        restore = true
        web.load(URLRequest(url: url))
    }

    private func updateNotice(_ d: LibWebDoc) {
        let missing = workspace.webDocFilesMissing(d)
        notice.isHidden = missing == 0
        notice.text = missing == 0 ? nil : String(format: L("%d file(s) of this web page are not on this device yet. They are downloaded when the workspace syncs."), missing)
    }

    private func showGone() {
        var c = UIContentUnavailableConfiguration.empty()
        c.image = UIImage(systemName: "globe")
        c.text = L("This web page is no longer in the workspace.")
        c.background.backgroundColor = .systemBackground
        contentUnavailableConfiguration = c
        navigationController?.setToolbarHidden(true, animated: false)
    }

    /// 改名 / 重新导入 / 同步拉到新版 / 文件下完了。
    private func refresh() {
        guard let d = workspace.webDocs.first(where: { $0.id == webId }) else { showGone(); return }
        updateBars()
        if d.manifest != loadedManifest || (!notice.isHidden && workspace.webDocFilesMissing(d) == 0) { load() } else if !notice.isHidden { updateNotice(d) }
    }

    func goHome() {
        guard let d = doc, let url = WebDocPage.url(webId: webId, path: d.entry) else { return }
        web.load(URLRequest(url: url))
    }

    // MARK: 导航

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        let main = action.targetFrame?.isMainFrame ?? true
        if action.navigationType == .reload, main { restore = true }   // 重新载入也由脚本滚回去（WebKit 自己恢复会被晚到的内容截短）
        guard main, let url = action.request.url, let scheme = url.scheme?.lowercased(), ![WebDocPage.scheme, "about", "data", "blob"].contains(scheme) else {
            decisionHandler(.allow)
            return
        }
        decisionHandler(.cancel)
        openOutside(url)
    }

    /// 指向本工作区的 `unireader://` 链接在 App 里开；外面的网站、邮件交给系统。
    private func openOutside(_ url: URL) {
        if DeepLink.isDeepLink(url) {
            if let t = NoteText.target(of: url, in: workspace) { (splitViewController as? WorkspaceSplitController)?.open(t) }
        } else {
            UIApplication.shared.open(url)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let u = webView.url, u.scheme == WebDocPage.scheme {
            UserDefaults.standard.set(String(u.path.drop { $0 == "/" }), forKey: WebDocPage.lastPathKey(webId))
        }
        updateBars()
    }

    /// 内存紧张时系统会收掉网页进程，留下一片白：重新载入，回到原处。
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { load() }

    /// `target="_blank"` / `window.open`：本网页里的就在这里开。
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            if url.scheme == WebDocPage.scheme { webView.load(URLRequest(url: url)) } else { openOutside(url) }
        }
        return nil
    }

    // MARK: JS 弹窗（不接的话 alert / confirm / prompt 会被悄悄吞掉）

    private func ask(_ message: String, cancel: Bool, field: String? = nil, done: @escaping (_ ok: Bool, _ text: String?) -> Void) {
        // 🔴 每个回调都必须答一次，不答 WebKit 会抛异常。弹不出来、或弹着时界面被换掉（没人点按钮）都按「取消」答
        let once = Once(done)
        guard view.window != nil, presentedViewController == nil else { return }
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        if let field { a.addTextField { $0.text = field } }
        if cancel { a.addAction(UIAlertAction(title: L("Cancel"), style: .cancel) { _ in once.answer(false, nil) }) }
        a.addAction(UIAlertAction(title: L("OK"), style: .default) { [weak a] _ in once.answer(true, a?.textFields?.first?.text) })
        present(a, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor () -> Void) {
        ask(message, cancel: false) { _, _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor (Bool) -> Void) {
        ask(message, cancel: true) { ok, _ in completionHandler(ok) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor (String?) -> Void) {
        ask(prompt, cancel: true, field: defaultText ?? "") { ok, text in completionHandler(ok ? text ?? "" : nil) }
    }

    // MARK: window.unireader

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
        let r = WebDocPage.answer(message, webId: webId, workspace: workspace, restore: &restore)
        replyHandler(r.value, r.error)
    }
}

/// 只答一次；一直没人答，放手时按「取消」答。
private final class Once: @unchecked Sendable {
    private var f: ((Bool, String?) -> Void)?
    init(_ f: @escaping (Bool, String?) -> Void) { self.f = f }
    func answer(_ ok: Bool, _ text: String?) { f?(ok, text); f = nil }
    deinit {
        guard let f else { return }
        nonisolated(unsafe) let last = f
        DispatchQueue.main.async { last(false, nil) }
    }
}
