import UIKit
import UniCore

/// 一道题的草稿纸：画布与工具条同草稿纸，上面浮着题目（可以收起）。笔迹、落库都在共用的 `ExerciseScratchHost`（和 Mac 同一张）。
@MainActor
final class ExerciseScratchViewController: ScratchPadViewController {
    private var lease: ExerciseScratchHost.Lease?
    private let question: String
    private let card = UIVisualEffectView(effect: UIGlassEffect())
    private static let cardHiddenKey = "exerciseScratchQuestionHidden"

    /// 题目 id 认不出来（不是 UUID）→ nil。
    init?(exercise e: Exercise, workspace: WorkspaceManager) {
        guard let l = ExerciseScratchHost.acquire(exerciseId: e.id, workspace: workspace, app: .shared) else { return nil }
        lease = l
        question = ExerciseCopyText.text([e])
        super.init(session: l.host.session, padID: l.host.padID, workspace: workspace)
        title = L("Scratch Paper")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func viewDidLoad() {
        super.viewDidLoad()
        buildCard()
        let toggle = UIBarButtonItem(title: L("Question"), image: UIImage(systemName: "text.page"), primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            self.card.isHidden.toggle()
            UserDefaults.standard.set(self.card.isHidden, forKey: Self.cardHiddenKey)
        })
        navigationItem.rightBarButtonItems = [navigationItem.rightBarButtonItem, toggle].compactMap { $0 }
        // 第一笔落下 / 只看题目时也要能退到后台不丢
        card.isHidden = UserDefaults.standard.bool(forKey: Self.cardHiddenKey)
    }

    private func buildCard() {
        let body = NoteText.makeView(workspace, compact: true) { _ in }
        body.markdown = question
        let scroll = UIScrollView()
        scroll.contentInset = .init(top: 12, left: 0, bottom: 12, right: 0)
        card.cornerConfiguration = .corners(radius: 20)
        card.clipsToBounds = true
        for v in [card, scroll, body] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false }
        scroll.addSubview(body)
        card.contentView.addSubview(scroll)
        view.addSubview(card)
        let guide = view.safeAreaLayoutGuide, inner = card.contentView
        // 题目短就贴着字高，长了最多占三成高、自己滚
        let fit = scroll.heightAnchor.constraint(equalTo: body.heightAnchor, constant: 24)
        fit.priority = .defaultHigh
        let wide = card.widthAnchor.constraint(equalTo: guide.widthAnchor, constant: -24)
        wide.priority = .defaultHigh
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: guide.topAnchor, constant: 8), card.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            wide, card.widthAnchor.constraint(lessThanOrEqualToConstant: 640),
            card.heightAnchor.constraint(lessThanOrEqualTo: guide.heightAnchor, multiplier: 0.3), fit,
            scroll.topAnchor.constraint(equalTo: inner.topAnchor), scroll.bottomAnchor.constraint(equalTo: inner.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: inner.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: inner.trailingAnchor),
            body.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor), body.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            body.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 16),
            body.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -16),
        ])
    }

    /// 放手：最后一个用的人放手时落库（`Lease` 析构）。会话里那张纸一直开着，不清 `openPadID`（Mac 也在用同一份规则）。
    override func left() {
        lease?.host.flush()
        lease = nil
    }

    override func padChanged() { title = L("Scratch Paper") }

    override func menu() -> [UIMenuElement] {
        guard let p = pad else { return [] }
        return [
            UIAction(title: L("Recenter"), image: UIImage(systemName: "scope")) { [weak self] _ in self?.canvas.recenter() },
            UIAction(title: L("Fit Content"), image: UIImage(systemName: "arrow.up.left.and.arrow.down.right")) { [weak self] _ in self?.canvas.fitContent() },
            UIAction(title: L("Insert Image…"), image: UIImage(systemName: "photo")) { [weak self] _ in self?.pickImage() },
        ] + paperMenus(p)
    }
}
