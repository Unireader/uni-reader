import MarkdownEngineNative
import UIKit
import UniCore

/// 这一组里的全部题：题号、题干开头、做得怎么样；点一行回到练习页那一道。
final class ExerciseListViewController: UITableViewController {
    private let items: [Exercise], index: Int
    private let answer: (Exercise) -> ExerciseDeck.Answer?
    private let pick: (Int) -> Void

    convenience init(deck: ExerciseDeck, pick: @escaping (Int) -> Void) { self.init(items: deck.items, index: deck.index, answer: deck.answer(for:), pick: pick) }

    init(items: [Exercise], index: Int, answer: @escaping (Exercise) -> ExerciseDeck.Answer?, pick: @escaping (Int) -> Void) {
        self.items = items
        self.index = index
        self.answer = answer
        self.pick = pick
        super.init(style: .plain)
        title = String(format: L("%d questions"), items.count)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground   // 半屏面板默认半透明，底下的题会透上来
        tableView.register(ExerciseListCell.self, forCellReuseIdentifier: "row")
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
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
        c.stem.preferredMaxLayoutWidth = max(80, t.layoutMarginsGuide.layoutFrame.width - 44 - (e.starred ? 32 : 0))
        c.show(stem: e.payload.stem.trimmedEnd, detail: [e.numberLabel, answer?.listText(for: e) ?? L("Not done yet")].compactMap { $0 }.joined(separator: " · "),
               answered: answer != nil, correct: answer?.correct, starred: e.starred, current: ip.row == index)
        return c
    }

    override func tableView(_ t: UITableView, didSelectRowAt ip: IndexPath) {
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
