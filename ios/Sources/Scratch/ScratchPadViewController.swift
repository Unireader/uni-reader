import Combine
import PhotosUI
import UIKit
import UniCore

/// 开着一张草稿纸：叠在书上面，返回就合上。底部一直是写字工具条。
@MainActor
class ScratchPadViewController: UIViewController, PHPickerViewControllerDelegate {
    let padID: UUID
    let session: DocSession
    let workspace: WorkspaceManager
    let canvas: ScratchPadView
    private(set) lazy var ink = InkToolbar(host: self, session: session, layers: false) { [weak self] in self?.updateItems() }
    private var bag = Set<AnyCancellable>()

    init(session: DocSession, padID: UUID, workspace: WorkspaceManager) {
        self.session = session
        self.padID = padID
        self.workspace = workspace
        canvas = ScratchPadView(session: session, padID: padID, workspace: workspace)
        super.init(nibName: nil, bundle: nil)
        session.openPadID = padID   // 撤销、擦除都认「眼下开着的那张」
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    var pad: ScratchPad? { session.scratchPads.first { $0.id == padID } }

    override func viewDidLoad() {
        super.viewDidLoad()
        // 从导航栏下沿铺起：画布不是滚动视图，系统不会给导航栏垫底色，铺到顶的话标题直接叠在书页的字上
        view.backgroundColor = .systemBackground
        canvas.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(canvas)
        NSLayoutConstraint.activate([
            canvas.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor), canvas.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            // 左右贴安全区：平板上书库栏浮在内容上面，贴屏幕边的话左边一截被它盖住
            canvas.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor), canvas.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
        ])
        canvas.onToolChange = { [weak self] in self?.updateItems() }
        ink.surface = canvas
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: L("More"), image: UIImage(systemName: "ellipsis"),
                                                            menu: UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in done(self?.menu() ?? []) }]))
        session.$scratchPads.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.padChanged() }.store(in: &bag)
        updateItems()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(false, animated: animated)
        navigationController?.setToolbarHidden(false, animated: animated)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isMovingFromParent || parent == nil || navigationController == nil else { return }   // 弹出面板盖住不算
        canvas.endStroke(cancelled: false)
        canvas.stopMotion()
        left()
    }

    /// 真的离开了（不是被面板盖住）。
    func left() { if session.openPadID == padID { session.openPadID = nil } }

    /// 改名、改纸样，或在别的设备上被删了。
    func padChanged() {
        guard pad != nil, let i = session.scratchPads.firstIndex(where: { $0.id == padID }) else {
            navigationController?.popViewController(animated: true)
            return
        }
        title = session.scratchPads[i].displayName(index: i)
    }

    private func updateItems() { toolbarItems = ink.items() }

    func change(_ f: (inout ScratchPad) -> Void) {
        guard let i = session.scratchPads.firstIndex(where: { $0.id == padID }) else { return }
        f(&session.scratchPads[i])
        session.scratchPads[i].updatedAt = .now
    }

    func menu() -> [UIMenuElement] {
        guard let p = pad else { return [] }
        return [
            UIAction(title: L("Recenter"), image: UIImage(systemName: "scope")) { [weak self] _ in self?.canvas.recenter() },
            UIAction(title: L("Fit Content"), image: UIImage(systemName: "arrow.up.left.and.arrow.down.right")) { [weak self] _ in self?.canvas.fitContent() },
            UIAction(title: String(format: L("Show Page %d"), p.anchorPage + 1), image: UIImage(systemName: "doc.text"), state: p.showPage ? .on : .off) { [weak self] _ in
                self?.change { $0.showPage.toggle() }
            },
        ] + paperMenus(p) + [renameAction(p),
            UIAction(title: L("Delete"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.askDelete() }]
    }

    func paperMenus(_ p: ScratchPad) -> [UIMenuElement] { Self.paperMenus(p) { [weak self] in self?.change($0) } }

    /// 底色与底纹。`change` = 怎么改这张纸（输入板上是发给 Mac）。
    static func paperMenus(_ p: ScratchPad, change: @escaping ((inout ScratchPad) -> Void) -> Void) -> [UIMenuElement] {
        let paper = UIMenu(title: L("Paper Color"), image: UIImage(systemName: "paintpalette"), children: ScratchPad.paperPalette.map { c in
            UIAction(title: L(c.name), image: UIImage(systemName: "circle.fill")?.withTintColor(c.color.nsColor, renderingMode: .alwaysOriginal),
                     state: c.color == p.bg ? .on : .off) { _ in change { $0.bg = c.color } }
        })
        let pattern = UIMenu(title: L("Pattern"), image: UIImage(systemName: p.pattern.icon), children: ScratchPattern.allCases.map { k in
            UIAction(title: k.label, image: UIImage(systemName: k.icon), state: k == p.pattern ? .on : .off) { _ in change { $0.pattern = k } }
        })
        return [paper, pattern]
    }

    func renameAction(_ p: ScratchPad) -> UIAction {
        UIAction(title: L("Rename"), image: UIImage(systemName: "pencil")) { [weak self] _ in
            Alerts.ask(L("Rename"), text: p.title, placeholder: self?.title ?? "", ok: L("Save"), in: self) { t in self?.change { $0.title = t } }
        }
    }

    private func askDelete() {
        let n = session.strokes(pad: padID).count
        Alerts.confirm(String(format: L("Delete “%@”?"), title ?? ""), message: n > 0 ? String(format: L("%d strokes on it will be deleted too."), n) : nil,
                       ok: L("Delete"), in: self) { [weak self] in
            guard let self else { return }
            self.session.removeScratchPad(id: self.padID)   // 界面跟着 `scratchPads` 的变化自己退回去
        }
    }

    // MARK: 放图（画板与题目草稿纸；系统的照片选择器，不用相册权限）

    func pickImage() {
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
