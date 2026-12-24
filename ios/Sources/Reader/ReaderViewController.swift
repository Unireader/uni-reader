import Combine
import UIKit
import UniCore
import UniStore

/// 读一本书的界面：阅读区 + 导航栏（目录 / 搜索 / 写字 / 更多）+ 写字时底部的工具条。
/// 一个界面一个 `DocTabModel`（装载、落库、收同步改动都在那里，和 Mac 同一份代码）。
@MainActor
final class ReaderViewController: UIViewController {
    let docTab: DocTabModel
    private let workspace: WorkspaceManager
    private let documentId: String
    private(set) var reader: ReaderView?
    private var bag = Set<AnyCancellable>()
    private var pens = PenPresets.load()
    private var penIndex = 0

    private var session: DocSession { docTab.session }

    init(workspace: WorkspaceManager, documentId: String) {
        self.workspace = workspace
        self.documentId = documentId
        docTab = DocTabModel(app: .shared, workspace: workspace)
        super.init(nibName: nil, bundle: nil)
        workspace.readers.register(self)
        docTab.isActive = true
        title = workspace.document(id: documentId)?.title
        hidesBottomBarWhenPushed = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    func isShowing(documentId id: String) -> Bool { docTab.docID == id }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ReaderPalette.void(night: NightMode.isOn)
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.style = .browser
        docTab.select(documentId)
        rebuild()
        // 装载好 / 文件下载到了 / 换了内容：阅读区跟着换
        session.$pdf.map { $0.map(ObjectIdentifier.init) }.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.rebuild() }.store(in: &bag)
        workspace.events.receive(on: DispatchQueue.main).sink { [weak self] e in
            guard let self, case .pdfDownloaded(let id) = e, id == self.documentId, self.session.pdf == nil else { return }
            self.docTab.reload()
        }.store(in: &bag)
        let sync = ServerSyncCoordinator.shared
        sync.$downloads.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.setNeedsUpdateContentUnavailableConfiguration() }.store(in: &bag)
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in self?.settle() }.store(in: &bag)
    }

    /// 露过面没有（手机上「返回书库 = 合上这本书」据此判断，刚推入时书库的出现通知不算返回）。
    private(set) var hasAppeared = false

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        hasAppeared = true
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        settle()
        navigationController?.setToolbarHidden(true, animated: animated)
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // 只有真的离开（返回书库 / 换了别的书）才收；弹出面板盖住不算
        if isMovingFromParent || parent == nil || navigationController == nil { close() }
    }

    /// 把还在排队的落库补齐、记下进度（退到后台、离开界面时）。
    private func settle() {
        guard !docTab.closed else { return }
        docTab.flushPersist()
        docTab.saveProgress(why: "离开阅读界面")
        workspace.flushBookkeeping()
    }

    /// 收掉这一篇。🔴 先结清落库再从工作区登记里摘掉（最后一个使用者放手时工作区会关库）。
    func close() {
        guard !docTab.closed else { return }
        reader?.teardown()
        docTab.close()
        workspace.readers.unregister(self)
        workspace.flushBookkeeping()
        workspace.reloadDocumentList()   // 书库那一行的「读到第几页」跟上
    }

    // MARK: 装配

    private func rebuild() {
        reader?.teardown()
        reader?.removeFromSuperview()
        reader = nil
        title = docTab.tabTitle
        setNeedsUpdateContentUnavailableConfiguration()
        guard session.pdf != nil else { updateItems(); return }
        let v = ReaderView(session: session, app: .shared, workspace: workspace)
        v.frame = view.bounds
        v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        v.onTap = { [weak self] in self?.toggleBars() }
        v.onAddNote = { [weak self] d in self?.edit(.new(d)) }
        v.onOpenNote = { [weak self] id, _ in
            guard let self, let n = self.session.textNotes.first(where: { $0.id == id }) else { return }
            self.edit(.edit(n))
        }
        v.onOpenImage = { [weak self] id, _ in self?.showImage(id) }
        v.pen = pens[penIndex]
        // 没有 Apple Pencil 的设备（iPhone）默认手指就能写
        v.fingerDraws = UserDefaults.standard.object(forKey: Self.fingerKey) as? Bool ?? (traitCollection.userInterfaceIdiom == .phone)
        view.insertSubview(v, at: 0)
        reader = v
        setContentScrollView(v.scrollView)
        updateItems()
    }

    private static let fingerKey = "iosFingerDraws"

    private func toggleBars() {
        guard let nav = navigationController else { return }
        nav.setNavigationBarHidden(!nav.isNavigationBarHidden, animated: true)
    }

    override var prefersHomeIndicatorAutoHidden: Bool { navigationController?.isNavigationBarHidden ?? false }

    /// 没有页面可显示时：还没下载 / 正在下载 / 打不开。
    override func updateContentUnavailableConfiguration(using state: UIContentUnavailableConfigurationState) {
        guard session.pdf == nil else { contentUnavailableConfiguration = nil; return }
        if let f = ServerSyncCoordinator.shared.downloadProgress(workspace, documentId: documentId) {
            var c = UIContentUnavailableConfiguration.loading()
            c.text = String(format: L("Downloading from the server… %d%%"), Int(f * 100))
            contentUnavailableConfiguration = c
            return
        }
        var c = UIContentUnavailableConfiguration.empty()
        c.image = UIImage(systemName: workspace.isServerWorkspace ? "icloud.and.arrow.down" : "doc.questionmark")
        c.text = workspace.isServerWorkspace ? L("Not Downloaded Yet") : L("Can’t open this PDF")
        if workspace.isServerWorkspace {
            c.button = .borderedProminent()
            c.button.title = L("Download from Server")
            c.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.download() }
        }
        contentUnavailableConfiguration = c
    }

    private func download() {
        Task {
            do { try await ServerSyncCoordinator.shared.downloadPDF(workspace, documentId: documentId) } catch { Alerts.report(error, in: self) }
            setNeedsUpdateContentUnavailableConfiguration()
        }
    }

    // MARK: 按钮

    private func updateItems() {
        guard let reader else { navigationItem.rightBarButtonItems = []; return }
        let writing = reader.tool != .read
        let contents = UIBarButtonItem(title: L("Contents"), image: UIImage(systemName: "list.bullet"), primaryAction: UIAction { [weak self] _ in self?.showContents() })
        let search = UIBarButtonItem(title: L("Search"), image: UIImage(systemName: "magnifyingglass"), primaryAction: UIAction { [weak self] _ in self?.showSearch() })
        let write = UIBarButtonItem(title: L("Write"), image: UIImage(systemName: "pencil.tip.crop.circle"), primaryAction: UIAction { [weak self] _ in self?.setTool(writing ? .read : .write) })
        write.isSelected = writing
        let more = UIBarButtonItem(title: L("More"), image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in done(self?.moreMenu() ?? []) }]))
        navigationItem.rightBarButtonItems = [more, write, search, contents]
        toolbarItems = inkItems()
        navigationController?.setToolbarHidden(!writing, animated: true)
    }

    private func moreMenu() -> [UIMenuElement] {
        let s = session
        let here = s.currentMark
        return [
            UIAction(title: L("Add Bookmark"), image: UIImage(systemName: "bookmark")) { [weak self] _ in self?.addBookmark(page: here.page, frac: here.frac) },
            UIAction(title: L("Go to Page…"), image: UIImage(systemName: "arrow.right.to.line")) { [weak self] _ in self?.askPage() },
            UIAction(title: L("Night Mode"), image: UIImage(systemName: "moon"), state: NightMode.isOn ? .on : .off) { _ in NightMode.toggle() },
        ]
    }

    private func setTool(_ t: ReaderTool) {
        reader?.tool = t
        updateItems()
    }

    /// 写字时底部的工具条：笔、橡皮、手指能不能写、撤销 / 重做。系统工具条，观感由系统给。
    private func inkItems() -> [UIBarButtonItem] {
        guard let reader else { return [] }
        let picks = pens.enumerated().map { i, p in
            UIAction(title: p.type.label,
                     image: UIImage(systemName: p.type.systemImage)?.withTintColor(p.color.nsColor.withAlphaComponent(1), renderingMode: .alwaysOriginal),
                     state: i == penIndex ? .on : .off) { [weak self] _ in
                guard let self else { return }
                self.penIndex = i
                self.reader?.pen = p
                self.setTool(.write)
            }
        }
        var items: [UIBarButtonItem]
        if traitCollection.horizontalSizeClass == .compact, picks.indices.contains(penIndex) {
            // 窄屏放不下几支笔：收进一个菜单
            let b = UIBarButtonItem(title: L("Pen"), image: picks[penIndex].image, menu: UIMenu(children: picks))
            b.isSelected = reader.tool == .write
            items = [b]
        } else {
            items = picks.enumerated().map { i, a in
                let b = UIBarButtonItem(title: a.title, image: a.image, primaryAction: a)
                b.isSelected = reader.tool == .write && i == penIndex
                return b
            }
        }
        let eraser = UIBarButtonItem(title: L("Eraser"), image: UIImage(systemName: "eraser"), primaryAction: UIAction { [weak self] _ in self?.setTool(.erase) })
        eraser.isSelected = reader.tool == .erase
        items.append(eraser)
        items.append(.flexibleSpace())
        let finger = UIBarButtonItem(title: L("Draw with Finger"), image: UIImage(systemName: "hand.draw"), primaryAction: UIAction { [weak self] _ in
            guard let self, let r = self.reader else { return }
            r.fingerDraws.toggle()
            UserDefaults.standard.set(r.fingerDraws, forKey: Self.fingerKey)
            self.updateItems()
        })
        finger.isSelected = reader.fingerDraws
        items.append(finger)
        items.append(.fixedSpace(8))
        for (redo, name, symbol) in [(false, "Undo", "arrow.uturn.backward"), (true, "Redo", "arrow.uturn.forward")] {
            items.append(UIBarButtonItem(title: L(name), image: UIImage(systemName: symbol), primaryAction: UIAction { [weak self] _ in
                self?.session.applyInkUndo(redo: redo)
            }))
        }
        return items
    }

    // MARK: 弹出的面板

    private func presentPanel(_ vc: UIViewController) {
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .pageSheet
        nav.sheetPresentationController?.detents = [.medium(), .large()]
        nav.sheetPresentationController?.prefersGrabberVisible = true
        present(nav, animated: true)
    }

    private func showContents() { presentPanel(ContentsViewController(session: session)) }

    private func showSearch() { presentPanel(SearchViewController(session: session)) }

    private func edit(_ target: NoteEditorTarget) { presentPanel(NoteEditorViewController(target: target, session: session)) }

    private func showImage(_ id: UUID) {
        guard let n = session.imageNotes.first(where: { $0.id == id }) else { return }
        presentPanel(ImageNoteViewController(note: n, url: workspace.imageInfo(sha256: n.image)?.url))
    }

    private func addBookmark(page: Int, frac: Double) {
        Alerts.ask(L("Add Bookmark"), placeholder: String(format: L("Page %d"), page + 1), ok: L("Add"), in: self) { [weak self] name in
            let title = name.isEmpty ? String(format: L("Page %d"), page + 1) : name
            _ = self?.session.addBookmark(page: page, frac: frac, title: title)
        }
    }

    private func askPage() {
        let n = session.pdf?.pageCount ?? 0
        Alerts.ask(L("Go to Page"), placeholder: "1 – \(n)", keyboard: .numberPad, ok: L("Go"), in: self) { [weak self] text in
            guard let p = Int(text), p >= 1, p <= n else { return }
            self?.session.jump(page: p - 1, frac: 0, kind: .list)
        }
    }
}
