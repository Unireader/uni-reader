import UIKit
import UniCore

/// 输入板上的一组习题（`PROTOCOL.md §4.9`）：题目、判题、进度都在 Mac，这里显示它算好的结果、把操作发回去。
/// 显示规则同本机的 `ExerciseViewController`；填空、主观题只能看（Mac 不收平板的作答）。
@MainActor
final class PadExerciseView: UIScrollView {
    private let link: PadLink
    /// 哪一组（Mac 给的范围键，原样存、原样发回）；空 = 没开。
    private(set) var scope = "", name = ""
    private(set) var items: [ExerciseWire.Item] = [], index = 0
    private(set) var filter = ExerciseFilter.all, offersUnanswered = true
    /// 第一份题目到了没有。
    private(set) var loaded = false
    /// 标题、按钮要重画。
    var onChange: () -> Void = {}

    private var picked: Set<String> = [], shownId = "", shownContent: ExercisePayload?, shownAt = Date()
    /// 交上去还没等到结果的那一道。
    private var submitting = ""
    private var originalShown: [String: Bool] = [:], originalFor = ""

    private let stack = UIStackView()
    private let metaLabel = PadExerciseView.label(.footnote), original = UIImageView()
    let stem = NoteText.makeView(nil, compact: true) { _ in }
    private let optionStack = UIStackView()
    private(set) var options: [ExerciseOptionView] = []
    private let hint = PadExerciseView.label(.body)
    private(set) lazy var submitButton = button(L("Submit"), prominent: true) { $0.submit() }
    private let resultIcon = UIImageView()
    let resultLabel = PadExerciseView.label(.headline)
    private lazy var resultRow = UIStackView(arrangedSubviews: [resultIcon, resultLabel])
    private let remarks = PadExerciseView.label(.footnote)
    private let explanation = TitledText(title: L("Explanation"), body: NoteText.makeView(nil, compact: true) { _ in })
    private lazy var retryButton = button(L("Try Again")) { $0.redo() }
    private var ratio: NSLayoutConstraint?

    init(link: PadLink) {
        self.link = link
        super.init(frame: .zero)
        backgroundColor = .systemBackground
        alwaysBounceVertical = true
        hint.text = L("Answer this one on the Mac. You can still use the scratch paper here.")
        original.contentMode = .scaleAspectFit
        original.backgroundColor = .white
        original.isAccessibilityElement = true
        original.accessibilityLabel = L("Original")
        for axis in [NSLayoutConstraint.Axis.horizontal, .vertical] { original.setContentCompressionResistancePriority(.init(1), for: axis) }
        resultIcon.setContentHuggingPriority(.required, for: .horizontal)
        resultIcon.preferredSymbolConfiguration = .init(textStyle: .title2)
        resultRow.spacing = 8
        optionStack.axis = .vertical
        optionStack.spacing = 8
        stack.axis = .vertical
        stack.spacing = 14
        for v in [metaLabel, original, stem, optionStack, hint, submitButton, resultRow, remarks, explanation, retryButton] as [UIView] { stack.addArrangedSubview(v) }
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let wide = stack.widthAnchor.constraint(equalTo: frameLayoutGuide.widthAnchor, constant: -40)
        wide.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentLayoutGuide.topAnchor, constant: 12), stack.bottomAnchor.constraint(equalTo: contentLayoutGuide.bottomAnchor, constant: -28),
            stack.centerXAnchor.constraint(equalTo: frameLayoutGuide.centerXAnchor),
            wide, stack.widthAnchor.constraint(lessThanOrEqualTo: frameLayoutGuide.widthAnchor, constant: -40), stack.widthAnchor.constraint(lessThanOrEqualToConstant: 760),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    var isOpen: Bool { !scope.isEmpty }
    var current: ExerciseWire.Item? { items.indices.contains(index) ? items[index] : nil }

    // MARK: 开关与下发

    func open(_ key: String) {
        guard key != scope else { return }
        (scope, name, items, index, loaded, shownId) = (key, "", [], 0, false, "")
        announce()
        onChange()
    }

    func close() {
        guard isOpen else { return }
        scope = ""
        items = []
        announce()
        onChange()
    }

    /// 告诉 Mac 这边开着哪一组（空 = 没开）。每次连上都说一遍：Mac 断线后还记着上次的。
    func announce() { link.send(["type": "exOpen", "scope": scope]) }

    func received(deck m: [String: Any]) {
        let key = PadWire.str(m, "scope")
        if key.isEmpty, isOpen {   // 那本书删了、工作区关了
            scope = ""
            items = []
            onChange()
            return
        }
        guard isOpen, key == scope else { return }
        name = PadWire.str(m, "title")
        filter = ExerciseFilter(rawValue: PadWire.int(m, "filter")) ?? .all
        offersUnanswered = PadWire.int(m, "noFilter") == 0
        items = PadWire.list(m).compactMap(ExerciseWire.parse)
        index = min(max(0, PadWire.int(m, "index")), max(0, items.count - 1))
        loaded = true
        show()
    }

    func received(index m: [String: Any]) {
        guard isOpen, PadWire.str(m, "scope") == scope, items.indices.contains(PadWire.int(m, "index")) else { return }
        index = PadWire.int(m, "index")
        show()
    }

    // MARK: 操作（`exAct`）

    private func act(_ n: Int, id: String = "", arg: String = "", num: Int = 0, ids: [String] = []) {
        link.send(["type": "exAct", "scope": scope, "act": n, "id": id, "arg": arg, "num": num, "ids": ids])
    }

    /// 先翻过去，不等 Mac。
    func go(_ i: Int) {
        guard items.indices.contains(i), i != index else { return }
        index = i
        link.send(["type": "exIndex", "scope": scope, "index": i])
        show()
    }

    func toggle(_ key: String) {
        guard let e = current?.exercise, current?.answer == nil, submitting != e.id else { return }
        if e.kind == .single {
            picked = [key]
            submit()
        } else {
            if picked.remove(key) == nil { picked.insert(key) }
            refresh()
        }
    }

    func submit() {
        guard let e = current?.exercise, current?.answer == nil, !picked.isEmpty else { return }
        submitting = e.id
        act(0, id: e.id, arg: Exercise.answerString(picked), num: Int(Date().timeIntervalSince(shownAt) * 1000))
        refresh()
    }

    func redo() {
        guard let e = current?.exercise else { return }
        act(3, num: index, ids: [e.id])
    }

    func redoAll() {
        if filter == .lastWrong {   // 已经开着时再发一次不动：先关再开，让 Mac 重挑一轮
            act(4, num: ExerciseFilter.all.rawValue)
            act(4, num: ExerciseFilter.lastWrong.rawValue)
        } else {
            act(3, num: 0, ids: items.map(\.exercise.id))
        }
    }

    func setFilter(_ f: ExerciseFilter) { act(4, num: f.rawValue) }
    func toggleStar() { if let e = current?.exercise { act(1, id: e.id, num: e.starred ? 0 : 1) } }
    func removeMistake() { if let e = current?.exercise { act(2, id: e.id) } }
    /// Mac 打开那篇、停在那一页，并让这边跟着看。
    func openSource() { if let e = current?.exercise { act(5, id: e.id) } }

    var showsOriginal: Bool { current.map { originalShown[$0.exercise.id] ?? $0.exercise.payload.figure } ?? false }
    func toggleOriginal() {
        guard let e = current?.exercise else { return }
        originalShown[e.id] = !showsOriginal
        refresh()
        onChange()
    }

    // MARK: 显示

    private func show() {
        defer { onChange() }
        stack.isHidden = current == nil
        guard let e = current?.exercise else { shownId = ""; return }
        if e.id != shownId {
            picked = []
            submitting = ""
            shownAt = Date()
            setContentOffset(CGPoint(x: 0, y: -adjustedContentInset.top), animated: false)
        }
        if e.id != shownId || e.payload != shownContent {
            shownId = e.id
            shownContent = e.payload
            stem.markdown = e.payload.stem.trimmedEnd
            explanation.set(e.payload.explanation ?? "")
            options.forEach { $0.removeFromSuperview() }
            options = !e.kind.isChoice ? [] : e.payload.options.map { o in
                ExerciseOptionView(option: o, multiple: e.kind == .multiple, body: NoteText.makeView(nil, compact: true) { _ in }) { [weak self] in self?.toggle(o.key) }
            }
            options.forEach(optionStack.addArrangedSubview)
        }
        if current?.answer != nil, submitting == e.id {
            submitting = ""
            picked = []
            if let right = current?.answer?.correct { UINotificationFeedbackGenerator().notificationOccurred(right ? .success : .error) }
        }
        refresh()
    }

    /// 选中、结果、按钮：正文不重排。
    private func refresh() {
        guard let it = current else { return }
        let e = it.exercise, a = it.answer
        metaLabel.text = e.headline(index: index, count: items.count)
        stem.isHidden = e.payload.stem.isEmpty
        loadOriginal(it)
        let chosen = a?.chosen ?? picked, truth = Set(e.payload.answer), known = a?.correct != nil
        for o in options {
            o.show(selected: chosen.contains(o.key), locked: a != nil || submitting == e.id,
                   mark: !known ? .none : truth.contains(o.key) ? .correct : chosen.contains(o.key) ? .wrong : .none)
        }
        optionStack.isHidden = options.isEmpty
        hint.isHidden = e.kind.isChoice
        submitButton.isHidden = a != nil || e.kind != .multiple
        submitButton.isEnabled = !picked.isEmpty && submitting != e.id
        resultRow.isHidden = a == nil
        let symbol: (String, UIColor) = switch a?.correct {
        case true?: ("checkmark.circle.fill", .systemGreen)
        case false?: ("xmark.circle.fill", .systemRed)
        case nil: ("questionmark.circle", .label)
        }
        resultIcon.image = UIImage(systemName: symbol.0)
        resultIcon.tintColor = symbol.1
        resultLabel.text = a?.resultText(for: e)
        let lines = a?.remarks(for: e, stats: it.stats) ?? []
        remarks.text = lines.joined(separator: "\n")
        remarks.isHidden = lines.isEmpty
        explanation.isHidden = a == nil || (e.payload.explanation ?? "").isEmpty
        retryButton.isHidden = a == nil
    }

    private func loadOriginal(_ it: ExerciseWire.Item) {
        let id = it.exercise.id
        guard it.hasOriginal, showsOriginal else {
            originalFor = ""
            setOriginal(nil)
            return
        }
        guard originalFor != id else { return }
        originalFor = id
        setOriginal(nil)
        let px = Int(min(1600, max(600, bounds.width * traitCollection.displayScale)))
        PadPages.exerciseImage(link.target, id: id, width: px) { [weak self] img in if self?.originalFor == id { self?.setOriginal(img) } }
    }

    var originalImage: UIImage? { original.image }

    private func setOriginal(_ img: CGImage?) {
        original.image = img.map { UIImage(cgImage: $0) }
        original.isHidden = img == nil
        ratio?.isActive = false
        ratio = img.map { original.heightAnchor.constraint(equalTo: original.widthAnchor, multiplier: CGFloat($0.height) / CGFloat(max(1, $0.width))) }
        ratio?.priority = .init(999)
        ratio?.isActive = true
    }

    private static func label(_ style: UIFont.TextStyle) -> UILabel {
        let l = UILabel()
        l.font = .preferredFont(forTextStyle: style)
        l.adjustsFontForContentSizeCategory = true
        l.numberOfLines = 0
        return l
    }

    private func button(_ title: String, prominent: Bool = false, _ f: @escaping (PadExerciseView) -> Void) -> UIButton {
        var c = prominent ? UIButton.Configuration.borderedProminent() : .bordered()
        c.title = title
        c.buttonSize = .large
        return UIButton(configuration: c, primaryAction: UIAction { [weak self] _ in if let self { f(self) } })
    }
}
