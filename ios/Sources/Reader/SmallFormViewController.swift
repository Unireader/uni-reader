import UIKit
import UniCore

/// 几行「名字 + 控件」的小表单，半屏弹出：加 / 改一个回顾点、一项目录。必填的没填时「保存」是灰的。
@MainActor
final class SmallFormViewController: UIViewController {
    private let hint: String
    private let rows: [(name: String, control: UIView)]
    private let valid: () -> Bool
    private let done: () -> Void
    private let first: UITextField?

    init(title: String, hint: String, rows: [(name: String, control: UIView)], valid: @escaping () -> Bool, done: @escaping () -> Void) {
        self.hint = hint
        self.rows = rows
        self.valid = valid
        self.done = done
        first = rows.lazy.compactMap { $0.control as? UITextField ?? ($0.control as? UIStackView)?.arrangedSubviews.first as? UITextField }.first
        super.init(nibName: nil, bundle: nil)
        self.title = title
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.leave() })
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .save, primaryAction: UIAction { [weak self] _ in self?.save() })
        func label(_ t: String, _ style: UIFont.TextStyle) -> UILabel {
            let l = UILabel()
            l.text = t
            l.font = .preferredFont(forTextStyle: style)
            l.adjustsFontForContentSizeCategory = true
            l.numberOfLines = 0
            return l
        }
        let stack = UIStackView(arrangedSubviews: [label(hint, .footnote)])
        for r in rows {
            let row = UIStackView(arrangedSubviews: [label(r.name, .headline), r.control])
            row.axis = .vertical
            row.spacing = 6
            stack.addArrangedSubview(row)
        }
        stack.axis = .vertical
        stack.spacing = 18
        let scroll = UIScrollView()
        scroll.keyboardDismissMode = .interactive
        for v in [scroll, stack] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false }
        view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor), scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor), stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])
        first?.addAction(UIAction { [weak self] _ in self?.changed() }, for: .editingChanged)
        changed()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if first?.text?.isEmpty == true { first?.becomeFirstResponder() }
    }

    /// 内容变了：「保存」能不能点。
    func changed() { navigationItem.rightBarButtonItem?.isEnabled = valid() }

    func save() {
        guard valid() else { return }
        done()
        leave()
    }

    /// 从列表里推进来的退回去，单独弹出的收起。
    private func leave() {
        if let nav = navigationController, nav.viewControllers.count > 1 { nav.popViewController(animated: true) } else { dismiss(animated: true) }
    }

    // MARK: 控件

    static func field(_ text: String, placeholder: String) -> UITextField {
        let f = UITextField()
        f.borderStyle = .roundedRect
        f.font = .preferredFont(forTextStyle: .body)
        f.adjustsFontForContentSizeCategory = true
        f.clearButtonMode = .whileEditing
        f.text = text
        f.placeholder = placeholder
        return f
    }

    /// 数字 + 加减。
    static func stepper(_ value: Int, in range: ClosedRange<Int>, text: @escaping (Int) -> String) -> (row: UIView, value: () -> Int) {
        let l = UILabel(), s = UIStepper()
        l.font = .preferredFont(forTextStyle: .body)
        l.adjustsFontForContentSizeCategory = true
        s.minimumValue = Double(range.lowerBound)
        s.maximumValue = Double(range.upperBound)
        s.value = Double(value)
        l.text = text(value)
        s.addAction(UIAction { [weak l, weak s] _ in l?.text = text(Int(s?.value ?? 0)) }, for: .valueChanged)
        let row = UIStackView(arrangedSubviews: [l, s])
        row.alignment = .center
        return (row, { Int(s.value) })
    }
}

/// 自建目录与回顾点的编辑面板（`docs/TOC-REVIEW-PLAN.md`）：写库都经 `WorkspaceManager+TOCReview`，界面靠通知重读。
@MainActor
enum TOCReviewForms {
    static func hint(_ s: DocSession, page: Int) -> String {
        let p = String(format: L("Page %d"), page + 1), chapter = TOCEntry.chapterLabel(for: page, in: s.toc)
        return chapter.isEmpty ? p : "\(chapter) · \(p)"
    }

    /// `mark` 的编号在库里已有 = 改，没有 = 加。
    static func review(_ mark: ReviewMark, isNew: Bool, hint: String, workspace: WorkspaceManager, report: @escaping (Error) -> Void) -> SmallFormViewController {
        let tag = SmallFormViewController.field(mark.tag, placeholder: L("Tag"))
        let period = SmallFormViewController.stepper(mark.period, in: 1...999) { String(format: L("Period %d"), $0) }
        let remark = UITextView()
        remark.font = .preferredFont(forTextStyle: .body)
        remark.adjustsFontForContentSizeCategory = true
        remark.backgroundColor = .secondarySystemBackground
        remark.layer.cornerRadius = 8
        remark.text = mark.remark
        remark.accessibilityLabel = L("Remark (optional)")
        remark.heightAnchor.constraint(equalToConstant: 96).isActive = true
        var form: SmallFormViewController!
        // 用过的标签直接点选
        let known = workspace.reviewTags(), pick = UIButton(configuration: .bordered())
        pick.configuration?.image = UIImage(systemName: "tag")
        pick.accessibilityLabel = L("Tag")
        pick.showsMenuAsPrimaryAction = true
        pick.isHidden = known.isEmpty
        pick.setContentHuggingPriority(.required, for: .horizontal)
        let tagRow = UIStackView(arrangedSubviews: [tag, pick])
        tagRow.spacing = 8
        form = SmallFormViewController(title: isNew ? L("Add Review Point") : L("Edit Review Point"), hint: hint,
                                       rows: [(L("Tag"), tagRow), (L("Period"), period.row), (L("Remark (optional)"), remark)],
                                       valid: { !ReviewMark.cleanTag(tag.text ?? "").isEmpty }) {
            var m = mark
            m.tag = ReviewMark.cleanTag(tag.text ?? "")
            m.period = period.value()
            m.remark = remark.text.trimmingCharacters(in: .whitespacesAndNewlines)
            m.updatedAt = .now
            if isNew { ReviewMark.lastTag = m.tag; ReviewMark.lastPeriod = m.period }
            do { try workspace.saveReviewMarks([m]) } catch { report(error) }
        }
        pick.menu = UIMenu(children: known.map { t in UIAction(title: t) { [weak form] _ in tag.text = t; form?.changed() } })
        return form
    }

    static func tocEntry(_ item: CustomTOCItem, isNew: Bool, session: DocSession, workspace: WorkspaceManager, documentId: String,
                         report: @escaping (Error) -> Void) -> SmallFormViewController {
        let name = SmallFormViewController.field(item.title, placeholder: L("Entry title"))
        let level = SmallFormViewController.stepper(item.level + 1, in: 1...(CustomTOCItem.maxLevel + 1)) { String(format: L("Level %d"), $0) }
        return SmallFormViewController(title: isNew ? L("Add Contents Entry") : L("Edit Contents Entry"), hint: hint(session, page: item.page),
                                       rows: [(L("Title"), name), (L("Level"), level.row)], valid: { CustomTOCItem.validTitle(name.text ?? "") }) { [weak session] in
            var x = item
            x.title = (name.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            x.level = level.value() - 1
            x.updatedAt = .now
            do {
                try workspace.saveCustomTOCItem(documentId: documentId, x)
                if isNew { session?.tocShowsPDF = false }   // PDF 自带目录正显示着的话，加了看不见
            } catch { report(error) }
        }
    }
}
