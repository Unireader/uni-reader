import Combine
import MarkdownEngineNative
import UIKit
import UniCore

/// 这一组里的全部题：题号、题干开头、做得怎么样；点一行回到练习页那一道。
/// 自己的题组还能长按一行、或「选择」几行一起整理（`ExerciseBatch`）；输入板上 Mac 的那一组只能看。
final class ExerciseListViewController: UITableViewController {
    private var items: [Exercise], index: Int
    private let answer: (Exercise) -> ExerciseDeck.Answer?
    private let pick: (Int) -> Void
    private var deck: ExerciseDeck?
    private var workspace: WorkspaceManager?
    /// 选着的（按题记，不按行：整理过后行会变）。
    private(set) var chosen = Set<String>()
    private var bag = Set<AnyCancellable>()

    convenience init(deck: ExerciseDeck, workspace: WorkspaceManager, pick: @escaping (Int) -> Void) {
        self.init(items: deck.items, index: deck.index, answer: deck.answer(for:), pick: pick)
        self.deck = deck
        self.workspace = workspace
    }

    init(items: [Exercise], index: Int, answer: @escaping (Exercise) -> ExerciseDeck.Answer?, pick: @escaping (Int) -> Void) {
        self.items = items
        self.index = index
        self.answer = answer
        self.pick = pick
        super.init(style: .plain)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground   // 半屏面板默认半透明，底下的题会透上来
        tableView.register(ExerciseListCell.self, forCellReuseIdentifier: "row")
        tableView.allowsMultipleSelectionDuringEditing = true
        if let deck {
            // 整理完（别处改了也一样）：列表跟着题组变，选着的留着
            deck.changes.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.reload() }.store(in: &bag)
        }
        refreshBars()
    }

    private func reload() {
        guard let deck else { return }
        if deck.items.isEmpty { dismiss(animated: true); return }
        items = deck.items
        index = deck.index
        chosen.formIntersection(items.map(\.id))
        tableView.reloadData()
        for (i, e) in items.enumerated() where isEditing && chosen.contains(e.id) { tableView.selectRow(at: IndexPath(row: i, section: 0), animated: false, scrollPosition: .none) }
        refreshBars()
    }

    // MARK: 选几道一起整理

    override func setEditing(_ editing: Bool, animated: Bool) {
        super.setEditing(editing, animated: animated)
        if !editing { chosen = [] }
        tableView.reloadData()   // 左边多出勾选的圈，题干的宽度变了
        refreshBars()
    }

    func setChosen(_ ids: Set<String>) {
        chosen = ids
        reload()
    }

    private func batch(_ list: [Exercise]) -> ExerciseBatch? {
        guard let deck, let workspace else { return nil }
        return ExerciseBatch(items: list, deck: deck, workspace: workspace, host: self)
    }

    /// 选着的那几道的菜单。
    func batchMenu() -> [UIMenuElement] { batch(items.filter { chosen.contains($0.id) })?.menu() ?? [] }

    private func refreshBars() {
        title = isEditing ? String(format: L("%d questions selected"), chosen.count) : String(format: L("%d questions"), items.count)
        guard isEditing else {
            navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
            navigationItem.rightBarButtonItem = deck == nil ? nil : UIBarButtonItem(title: L("Select"), primaryAction: UIAction { [weak self] _ in self?.setEditing(true, animated: true) })
            navigationController?.setToolbarHidden(true, animated: true)
            return
        }
        let all = chosen.count == items.count
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: all ? L("Deselect All") : L("Select All"), primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            self.setChosen(all ? [] : Set(self.items.map(\.id)))
        })
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.setEditing(false, animated: true) })
        let more = UIBarButtonItem(title: L("Actions"), image: UIImage(systemName: "ellipsis"),
                                   menu: UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in done(self?.batchMenu() ?? []) }]))
        let delete = UIBarButtonItem(title: L("Delete"), image: UIImage(systemName: "trash"), primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            self.batch(self.items.filter { self.chosen.contains($0.id) })?.askDelete()
        })
        for b in [more, delete] { b.isEnabled = !chosen.isEmpty }
        setToolbarItems([delete, .flexibleSpace(), more], animated: false)
        navigationController?.setToolbarHidden(false, animated: true)
    }

    override func tableView(_ t: UITableView, contextMenuConfigurationForRowAt ip: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        guard !isEditing, let b = batch([items[ip.row]]) else { return nil }
        return UIContextMenuConfiguration(actionProvider: { _ in UIMenu(children: b.menu()) })
    }

    override func tableView(_ t: UITableView, didDeselectRowAt ip: IndexPath) {
        guard isEditing else { return }
        chosen.remove(items[ip.row].id)
        refreshBars()
    }

    private var placed = false
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard !placed, items.indices.contains(index) else { return }
        placed = true
        tableView.scrollToRow(at: IndexPath(row: index, section: 0), at: .middle, animated: false)
    }

    override func tableView(_ t: UITableView, numberOfRowsInSection s: Int) -> Int { items.count }

    override func tableView(_ t: UITableView, cellForRowAt ip: IndexPath) -> UITableViewCell {
        let c = t.dequeueReusableCell(withIdentifier: "row", for: ip) as! ExerciseListCell, e = items[ip.row]
        let answer = answer(e)
        // 行自己量高时正文还没有宽度：先告诉它大约多宽（减去图标、间距、收藏的星）
        c.stem.preferredMaxLayoutWidth = max(80, t.layoutMarginsGuide.layoutFrame.width - 44 - (e.starred ? 32 : 0) - (isEditing ? 40 : 0))
        c.show(stem: e.payload.stem.trimmedEnd, detail: [e.numberLabel, answer?.listText(for: e) ?? L("Not done yet")].compactMap { $0 }.joined(separator: " · "),
               answered: answer != nil, correct: answer?.correct, starred: e.starred, current: ip.row == index)
        return c
    }

    override func tableView(_ t: UITableView, didSelectRowAt ip: IndexPath) {
        if isEditing {
            chosen.insert(items[ip.row].id)
            refreshBars()
            return
        }
        dismiss(animated: true)
        pick(ip.row)
    }
}

/// 一行：做得怎么样的图标、排好版的题干（最多两行）、题号与上次的作答。
private final class ExerciseListCell: UITableViewCell {
    private let icon = UIImageView()
    private let detail = UILabel()
    let stem = MarkdownStaticView(baseSize: Float(NoteText.fontSize))

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        MarkdownLook.applyCompact(stem.engine)
        MarkdownLook.track(stem)
        stem.engine.setMaxLines(2)
        stem.acceptsMouse = false   // 点整行都是选这一题
        restyle()
        stem.onAppearanceChange = { [weak self] _ in self?.restyle(); self?.stem.refresh() }
        detail.font = .preferredFont(forTextStyle: .footnote)
        detail.adjustsFontForContentSizeCategory = true
        icon.preferredSymbolConfiguration = .init(textStyle: .title3)
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        let text = UIStackView(arrangedSubviews: [stem, detail])
        text.axis = .vertical
        text.spacing = 4
        let row = UIStackView(arrangedSubviews: [icon, text])
        row.spacing = 12
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        let m = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: m.leadingAnchor), row.trailingAnchor.constraint(equalTo: m.trailingAnchor),
            row.topAnchor.constraint(equalTo: m.topAnchor), row.bottomAnchor.constraint(equalTo: m.bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    private func restyle() { MarkdownLook.applySystem(stem.engine, appearance: traitCollection, fontSize: NoteText.fontSize) }

    func show(stem text: String, detail d: String, answered: Bool, correct: Bool?, starred: Bool, current: Bool) {
        if stem.markdown != text { stem.markdown = text }
        stem.isHidden = text.isEmpty   // 完形填空没有题干
        detail.text = d
        icon.image = UIImage(systemName: !answered ? "circle" : correct == nil ? "questionmark.circle" : correct == true ? "checkmark.circle.fill" : "xmark.circle.fill")
        icon.tintColor = correct == true ? .systemGreen : correct == false ? .systemRed : .label
        accessoryView = starred ? UIImageView(image: UIImage(systemName: "star.fill")) : nil
        accessibilityTraits = current ? [.button, .selected] : .button
    }
}
