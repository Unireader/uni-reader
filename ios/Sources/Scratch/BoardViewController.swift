import Combine
import PhotosUI
import UIKit
import UniCore

/// 一篇画板笔记：画布与工具条同草稿纸，另外能放图、能分页。装载、落库、收同步改动都在 `DocTabModel+Board`（和 Mac 同一份）。
@MainActor
final class BoardViewController: ScratchPadViewController, DocScreen, PHPickerViewControllerDelegate {
    let docTab: DocTabModel
    private(set) var hasAppeared = false
    private var watch = Set<AnyCancellable>()

    init(workspace: WorkspaceManager, id: UUID) {
        docTab = DocTabModel(app: .shared, workspace: workspace)
        docTab.isActive = true
        docTab.openBoard(id)
        super.init(session: docTab.session, padID: id, workspace: workspace)
        workspace.readers.register(self)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    func isShowing(documentId: String) -> Bool { false }

    override func viewDidLoad() {
        super.viewDidLoad()
        canvas.onPageChange = { [weak self] in self?.showPageNumber() }
        // 书库里删掉、或在别的设备上删了：清掉会话（别再落库写回去），界面退回
        workspace.$boards.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.docTab.closeBoardIfGone() }.store(in: &watch)
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in self?.settle() }.store(in: &watch)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        hasAppeared = true
        ink.reloadPens()
    }

    private func settle() {
        guard !docTab.closed else { return }
        canvas.endStroke(cancelled: false)
        docTab.flushPersist()
        workspace.flushBookkeeping()
    }

    override func left() { close() }

    /// 收掉这一篇。🔴 先结清落库再从工作区登记里摘掉（最后一个使用者放手时工作区会关库）。
    func close() {
        guard !docTab.closed else { return }
        canvas.endStroke(cancelled: false)
        docTab.close()
        workspace.readers.unregister(self)
        workspace.flushBookkeeping()
    }

    override func padChanged() {
        guard let p = pad else {
            if hasAppeared { (splitViewController as? WorkspaceSplitController)?.boardGone(self) }
            return
        }
        title = p.title.isEmpty ? L("Untitled Board") : p.title
        showPageNumber()
    }

    private func showPageNumber() {
        navigationItem.subtitle = canvas.paged ? "\(canvas.currentPage + 1) / \(session.boardPages.count)" : nil
    }

    // MARK: 菜单

    override func menu() -> [UIMenuElement] {
        guard let p = pad else { return [] }
        let photo = UIAction(title: L("Insert Image…"), image: UIImage(systemName: "photo")) { [weak self] _ in self?.pickImage() }
        guard canvas.paged else {
            return [
                UIAction(title: L("Recenter"), image: UIImage(systemName: "scope")) { [weak self] _ in self?.canvas.recenter() },
                UIAction(title: L("Fit Content"), image: UIImage(systemName: "arrow.up.left.and.arrow.down.right")) { [weak self] _ in self?.canvas.fitContent() },
                photo,
            ] + paperMenus(p) + [renameAction(p)]
        }
        let i = canvas.currentPage, s = session
        guard s.boardPages.indices.contains(i) else { return [photo, renameAction(p)] }
        func templates(_ title: String, now: BoardTemplate?, pages: @escaping () -> Set<Int>) -> UIMenu {
            UIMenu(title: title, image: UIImage(systemName: "square.grid.3x3"), children: BoardTemplate.allCases.map { t in
                UIAction(title: t.label, state: t == now ? .on : .off) { _ in s.setBoardTemplate(t, pages: pages()) }
            })
        }
        let page = UIMenu(title: String(format: L("Page %d"), i + 1), options: .displayInline, children: [
            UIAction(title: L("Insert Page Before"), image: UIImage(systemName: "arrow.up.doc")) { _ in s.insertBoardPage(at: i) },
            UIAction(title: L("Insert Page After"), image: UIImage(systemName: "arrow.down.doc")) { _ in s.insertBoardPage(at: i + 1) },
            templates(L("Page Background"), now: s.boardPages[i].template) { [i] },
            UIAction(title: L("Delete Page…"), image: UIImage(systemName: "trash"),
                     attributes: s.boardPages.count > 1 ? .destructive : .disabled) { [weak self] _ in self?.askDeletePage(i) },
        ])
        return [page, templates(L("Background for All Pages"), now: nil) { Set(s.boardPages.indices) },
                UIAction(title: L("Go to Page…"), image: UIImage(systemName: "arrow.right.to.line")) { [weak self] _ in self?.askPage() },
                photo, paperMenus(p)[0], renameAction(p)]
    }

    /// 页上有内容就先问一句（删页不进撤销栈——后面各页的位置都变了）。
    private func askDeletePage(_ i: Int) {
        let s = session
        guard s.scratchStrokes.contains(where: { s.boardPageIndex(of: $0) == i }) || s.boardImages.contains(where: { s.boardPageIndex(of: $0) == i }) else {
            s.deleteBoardPages([i])
            return
        }
        Alerts.confirm(L("Delete this page?"), message: L("The strokes and images on it are deleted too. This cannot be undone."), ok: L("Delete"), in: self) {
            s.deleteBoardPages([i])
        }
    }

    private func askPage() {
        let n = session.boardPages.count
        Alerts.ask(L("Go to Page"), placeholder: "1 – \(n)", keyboard: .numberPad, ok: L("Go"), in: self) { [weak self] t in
            guard let p = Int(t), p >= 1, p <= n else { return }
            self?.canvas.goToPage(p - 1)
        }
    }

    // MARK: 放图（系统的照片选择器，不用相册权限）

    private func pickImage() {
        var c = PHPickerConfiguration()
        c.filter = .images
        c.selectionLimit = 0
        let p = PHPickerViewController(configuration: c)
        p.delegate = self
        present(p, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        Task {
            var items: [(data: Data, name: String)] = []
            for r in results {
                let data: Data? = await withCheckedContinuation { done in
                    _ = r.itemProvider.loadDataRepresentation(for: .image) { d, _ in done.resume(returning: d) }
                }
                if let data { items.append((data, r.itemProvider.suggestedName ?? "")) }
            }
            canvas.insertImages(items, at: canvas.vp.toCanvas(CGPoint(x: canvas.bounds.midX, y: canvas.bounds.midY)))
        }
    }
}
