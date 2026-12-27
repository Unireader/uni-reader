import Combine
import UIKit
import UniCore
import UniStore

/// 读一本书的界面：阅读区 + 导航栏（目录 / 搜索 / 写字 / 更多）+ 写字时底部的工具条。
/// 一个界面一个 `DocTabModel`（装载、落库、收同步改动都在那里，和 Mac 同一份代码）。
@MainActor
final class ReaderViewController: UIViewController, DocScreen {
    let docTab: DocTabModel
    let workspace: WorkspaceManager
    private let documentId: String
    private(set) var reader: ReaderView?
    private var bag = Set<AnyCancellable>()
    private(set) lazy var ink = InkToolbar(host: self, session: session, layers: true) { [weak self] in self?.updateItems() }

    var session: DocSession { docTab.session }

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
        // 后台文字识别的进度（排队、跑完一页、出错）写在标题下面
        workspace.ocrJobs.changes.receive(on: DispatchQueue.main).sink { [weak self] hash in
            guard let self, hash == self.session.contentHash else { return }
            self.navigationItem.subtitle = OCRMenu.status(of: self.session)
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
        ink.reloadPens()   // 草稿纸上可能换过笔
        if let reader { navigationController?.setToolbarHidden(reader.tool == .read, animated: animated) }
    }

    func openPad(_ id: UUID) {
        guard session.scratchPads.contains(where: { $0.id == id }) else { return }
        navigationController?.pushViewController(ScratchPadViewController(session: session, padID: id, workspace: workspace), animated: true)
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
    func settle() {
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
        v.onOpenNote = { [weak self] id, _ in self?.showNote(id) }
        v.onSetup = { [weak self] in self?.revealPending() }
        v.onOpenImage = { [weak self] id, _ in self?.showImage(id) }
        v.onOpenPad = { [weak self] in self?.openPad($0) }
        v.onNewPad = { [weak self] page, nx, ny in
            guard let self else { return }
            self.openPad(self.session.addScratchPad(page: page, nx: nx, ny: ny).id)
        }
        v.onOpenReview = { [weak self] id, pin in self?.showReview(id, from: pin) }
        v.onAddReview = { [weak self] page, frac in self?.addReview(page: page, frac: frac) }
        v.onAddTOCEntry = { [weak self] page, frac in self?.addTOCEntry(page: page, frac: frac) }
        ink.surface = v
        v.onToolChange = { [weak self] in self?.updateItems() }
        view.insertSubview(v, at: 0)
        reader = v
        setContentScrollView(v.scrollView)
        updateItems()
    }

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

    func updateItems() {
        guard let reader else { navigationItem.rightBarButtonItems = []; return }
        let writing = reader.tool != .read
        let contents = UIBarButtonItem(title: L("Contents"), image: UIImage(systemName: "list.bullet"), primaryAction: UIAction { [weak self] _ in self?.showContents() })
        let search = UIBarButtonItem(title: L("Search"), image: UIImage(systemName: "magnifyingglass"), primaryAction: UIAction { [weak self] _ in self?.showSearch() })
        let write = UIBarButtonItem(title: L("Write"), image: UIImage(systemName: "pencil.tip.crop.circle"), primaryAction: UIAction { [weak self] _ in self?.ink.setTool(writing ? .read : .write) })
        write.isSelected = writing
        let more = UIBarButtonItem(title: L("More"), image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in done(self?.moreMenu() ?? []) }]))
        navigationItem.rightBarButtonItems = [more, write, search, contents]
        toolbarItems = ink.items()
        navigationController?.setToolbarHidden(!writing, animated: true)
    }

    private func moreMenu() -> [UIMenuElement] {
        let s = session
        let here = s.currentMark
        let pads = s.scratchPads.enumerated().map { i, p in
            UIAction(title: p.displayName(index: i), subtitle: String(format: L("Page %d"), p.anchorPage + 1)) { [weak self] _ in self?.openPad(p.id) }
        }
        let new = UIAction(title: L("New Scratchpad"), image: UIImage(systemName: "plus")) { [weak self] _ in
            self?.reader?.onNewPad(here.page, 0.5, min(1, max(0, here.frac + 0.2)))
        }
        return [
            UIMenu(title: L("Scratchpads"), image: UIImage(systemName: "square.and.pencil"), children: pads + [new]),
            UIAction(title: L("Add Bookmark"), image: UIImage(systemName: "bookmark")) { [weak self] _ in self?.addBookmark(page: here.page, frac: here.frac) },
            UIAction(title: L("Reviews"), image: UIImage(systemName: "arrow.trianglehead.clockwise")) { [weak self] _ in self?.showReviews() },
            OCRMenu.submenu(session: s, documentId: documentId, in: workspace, from: self),
            UIAction(title: L("Go to Page…"), image: UIImage(systemName: "arrow.right.to.line")) { [weak self] _ in self?.askPage() },
            UIAction(title: L("Night Mode"), image: UIImage(systemName: "moon"), state: NightMode.isOn ? .on : .off) { _ in NightMode.toggle() },
        ]
    }

    // MARK: 弹出的面板

    private func presentPanel(_ vc: UIViewController) {
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .pageSheet
        nav.sheetPresentationController?.detents = [.medium(), .large()]
        nav.sheetPresentationController?.prefersGrabberVisible = true
        present(nav, animated: true)
    }

    private func showContents() { presentPanel(ContentsViewController(session: session, workspace: workspace)) }

    // MARK: 回顾点与自建目录（`docs/TOC-REVIEW-PLAN.md`）

    func showReviews() {
        presentPanel(ReviewListViewController(session: session, workspace: workspace) { [weak self] m in
            (self?.splitViewController as? WorkspaceSplitController)?.open(documentId: m.documentId, page: m.page, frac: m.frac, fromLink: true)
        })
    }

    private func addReview(page: Int, frac: Double) {
        let m = ReviewMark(documentId: documentId, page: page, frac: frac, tag: ReviewMark.lastTag, period: ReviewMark.lastPeriod)
        presentPanel(TOCReviewForms.review(m, isNew: true, hint: TOCReviewForms.hint(session, page: page), workspace: workspace) { [weak self] in Alerts.report($0, in: self) })
    }

    private func addTOCEntry(page: Int, frac: Double) {
        let s = session
        let item = CustomTOCItem(page: page, frac: frac, level: CustomTOCItem.defaultLevel(page: page, frac: frac, in: s.customTOC), title: "", seq: (s.customTOC.map(\.seq).max() ?? -1) + 1)
        presentPanel(TOCReviewForms.tocEntry(item, isNew: true, session: s, workspace: workspace, documentId: documentId) { [weak self] in Alerts.report($0, in: self) })
    }

    /// 点了页边的回顾点：说明 + 看完 / 编辑 / 删除。
    func showReview(_ id: UUID, from pin: UIView) {
        guard let m = session.reviewMarks.first(where: { $0.id == id }) else { return }
        let foot = String(format: L("Page %d"), m.page + 1) + (m.reviews > 0 ? " · " + String(format: L("Reviewed %d time(s)"), m.reviews) : "")
        let a = UIAlertController(title: "\(m.tag) · \(String(format: L("Period %d"), m.period))", message: m.remark.isEmpty ? foot : m.remark + "\n" + foot, preferredStyle: .actionSheet)
        func add(_ title: String, _ style: UIAlertAction.Style = .default, _ f: @escaping (ReaderViewController) throws -> Void) {
            a.addAction(UIAlertAction(title: title, style: style) { [weak self] _ in
                guard let self else { return }
                do { try f(self) } catch { Alerts.report(error, in: self) }
            })
        }
        add(String(format: L("Reviewed — move to period %d"), m.period + ReviewMark.advanceStep)) {
            var x = m
            x.advance(by: ReviewMark.advanceStep)
            try $0.workspace.saveReviewMarks([x])
        }
        add(L("Edit…")) { me in
            me.presentPanel(TOCReviewForms.review(m, isNew: false, hint: TOCReviewForms.hint(me.session, page: m.page), workspace: me.workspace) { [weak me] in Alerts.report($0, in: me) })
        }
        add(L("Delete"), .destructive) { try $0.workspace.deleteReviewMarks([m]) }
        a.addAction(UIAlertAction(title: L("Cancel"), style: .cancel))
        a.popoverPresentationController?.sourceView = pin
        present(a, animated: true)
    }

    private func showSearch() { presentPanel(SearchViewController(session: session)) }

    func showNote(_ id: UUID) {
        guard let n = session.textNotes.first(where: { $0.id == id }) else { return }
        presentPanel(NoteEditorViewController(target: .edit(n), session: session, workspace: workspace) { [weak self] t in
            (self?.splitViewController as? WorkspaceSplitController)?.open(t)
        })
    }

    // MARK: 从链接打开：到哪一页 / 哪条批注

    private var pending: (page: Int?, note: UUID?, frac: Double)?
    /// 到了那一页之后要找的词。
    private var pendingTerm: (term: String, page: Int)?

    /// 阅读区还没落位就先记着，落位后再去。
    func reveal(page: Int?, note: UUID?, frac: Double = 0) {
        pending = (page, note, frac)
        if reader?.didSetup == true { revealPending() }
    }

    /// 从全工作区搜索来：阅读区落位后找这个词，停在 `page` 上的第一处。
    func find(_ term: String, startingAt page: Int) {
        pendingTerm = (term, page)
        if reader?.didSetup == true { findPending() }
    }

    private func findPending() {
        guard let t = pendingTerm else { return }
        pendingTerm = nil
        session.find(t.term, startingAt: t.page)
    }

    private func revealPending() {
        defer { findPending() }
        guard let p = pending else { return }
        pending = nil
        let s = session
        if let id = p.note {
            let at = s.textNotes.first { $0.id == id }.map { ($0.page, Double($0.anchor.minY)) }
                ?? s.highlights.first { $0.id == id }.map { ($0.page, Double($0.anchor.minY)) }
                ?? s.imageNotes.first { $0.id == id }.map { ($0.page, Double($0.anchor.minY)) }
                ?? s.bookmarks.first { $0.id == id }.map { ($0.page, $0.frac) }
            if let at {
                s.jump(page: at.0, frac: max(0, at.1 - 0.1), kind: .list)
                showNote(id)
                return
            }
        }
        if let page = p.page { s.jump(page: page, frac: p.frac, kind: .list) }
    }

    private func edit(_ target: NoteEditorTarget) { presentPanel(NoteEditorViewController(target: target, session: session, workspace: workspace)) }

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
