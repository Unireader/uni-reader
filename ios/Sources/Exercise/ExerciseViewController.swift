import Combine
import MarkdownEngineNative
import UIKit
import UniCore

/// 做一组习题：一次一道（`EXERCISE-PLAN.md`）。判题、筛选、停在哪一道、草稿都在共用的 `ExerciseDeck`，
/// 这里只管显示和把点按交给它；哪些东西什么时候露出来，规则同 Mac 的 `ExercisePracticeView`。
@MainActor
final class ExerciseViewController: UIViewController {
    let deck: ExerciseDeck
    let workspace: WorkspaceManager
    let scroll = UIScrollView()
    private let stack = UIStackView()

    /// 多选勾着、还没交的。
    var picked: Set<String> = []
    /// 眼下显示的是哪一道、它的内容（没变就只刷新状态，不重排正文）。
    private(set) var shownId = ""
    private var shownContent: ExercisePayload?
    var shownAt = Date()
    var pendingAutoNext: DispatchWorkItem? { willSet { pendingAutoNext?.cancel() } }
    /// 开着的编辑面板（作答 / 笔记）是给哪一道的。
    var sheetFor: (id: String, sheet: MarkdownSheet)?
    /// 用户自己开关过「原题」的（没动过的按题目有没有图）。
    var originalShown: [String: Bool] = [:]
    var originalFor = ""
    /// 收起来的文章。
    private var foldedPassages: Set<String> = []
    /// 文章在左、题目在右（够宽时）；否则文章在题目上面，能折叠。
    private(set) var sideBySide = false
    let passageColumn = PassageColumn()
    private let divider = UIView()
    private var passageFor = ""
    private var stacked: [NSLayoutConstraint] = [], split: [NSLayoutConstraint] = []

    // 从上到下
    let metaLabel = ExerciseViewController.label(.footnote)
    let passageButton = UIButton(configuration: .plain())
    private(set) lazy var passageView = makeText()
    let originalView = UIImageView()
    private var originalRatio: NSLayoutConstraint?
    private(set) lazy var stemView = makeText()
    let optionStack = ExerciseViewController.column(8)
    private(set) var options: [ExerciseOptionView] = []
    private let blankStack = ExerciseViewController.column(10)
    private(set) var blanks: [UITextField] = []
    private(set) lazy var draftView = makeText()
    private(set) lazy var writeButton = button(L("Write Answer"), "square.and.pencil") { $0.writeAnswer() }
    private(set) lazy var submitButton = button(L("Submit"), nil, prominent: true) { $0.submit() }
    let resultIcon = UIImageView(), resultLabel = ExerciseViewController.label(.headline)
    private lazy var resultRow = UIStackView(arrangedSubviews: [resultIcon, resultLabel])
    let remarks = ExerciseViewController.label(.footnote)
    private(set) lazy var rightButton = button(L("I Got It Right"), "checkmark") { $0.judge(true) }
    private(set) lazy var wrongButton = button(L("I Got It Wrong"), "xmark") { $0.judge(false) }
    private(set) lazy var flipButton = button(L("Mark as Wrong"), "arrow.left.arrow.right") { $0.flipVerdict() }
    private lazy var judgeRow = UIStackView(arrangedSubviews: [rightButton, wrongButton])
    private(set) lazy var mine = section(L("Your Answer"))
    private(set) lazy var reference = section(L("Reference Answer"))
    private(set) lazy var feedback = section(L("Agent Feedback"))
    private(set) lazy var explanation = section(L("Explanation"))
    private(set) lazy var note = section(L("My Note"))
    private(set) lazy var noteButton = button(L("Write Note"), "note.text") { $0.writeNote() }
    private(set) lazy var retryButton = button(L("Try Again"), "arrow.counterclockwise") { $0.retry() }
    private(set) lazy var mistakeButton = button(L("Remove from Mistakes"), "bookmark.slash") { $0.removeMistake() }

    private(set) lazy var starItem = UIBarButtonItem(primaryAction: UIAction { [weak self] _ in self?.toggleStar() })
    private(set) lazy var prevItem = item(L("Previous"), "chevron.left") { $0.go($0.deck.index - 1) }
    private(set) lazy var nextItem = item(L("Next"), "chevron.right") { $0.go($0.deck.index + 1) }
    private(set) lazy var listItem = item(L("List"), "list.bullet") { $0.showList() }
    private(set) lazy var scratchItem = item(L("Scratch Paper"), "pencil.and.scribble") { $0.openScratch() }
    private var bag = Set<AnyCancellable>()

    init(deck: ExerciseDeck, workspace: WorkspaceManager) {
        self.deck = deck
        self.workspace = workspace
        super.init(nibName: nil, bundle: nil)
        title = workspace.exerciseScopeTitle(deck.scope)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    // MARK: 搭界面

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.largeTitleDisplayMode = .never
        let more = UIBarButtonItem(title: L("More"), image: UIImage(systemName: "ellipsis"),
                                   menu: UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in done(self?.menu() ?? []) }]))
        navigationItem.rightBarButtonItems = [more, starItem]
        toolbarItems = [prevItem, .flexibleSpace(), listItem, scratchItem, .flexibleSpace(), nextItem]
        buildColumn()
        layoutColumn()
        deck.changes.sink { [weak self] _ in self?.show() }.store(in: &bag)
        workspace.wiki.changes.receive(on: DispatchQueue.main).sink { [weak self] in
            guard let self else { return }
            for v in [self.stemView, self.explanation.body, self.note.body] { v.reloadWiki() }
        }.store(in: &bag)
        show()
    }

    private func buildColumn() {
        passageButton.contentHorizontalAlignment = .leading
        passageButton.addAction(UIAction { [weak self] _ in self?.togglePassage() }, for: .primaryActionTriggered)
        let follow = passageView.onLinkClick
        passageView.onLinkClick = { [weak self] link in
            if let key = ExercisePassage.blankKey(fromLink: link.target) { self?.goBlank(key); return true }
            return follow?(link) ?? false
        }
        originalView.contentMode = .scaleAspectFit
        for axis in [NSLayoutConstraint.Axis.horizontal, .vertical] { originalView.setContentCompressionResistancePriority(.init(1), for: axis) }
        originalView.backgroundColor = .white
        originalView.isAccessibilityElement = true
        originalView.accessibilityLabel = L("Original")
        resultIcon.setContentHuggingPriority(.required, for: .horizontal)
        resultIcon.preferredSymbolConfiguration = .init(textStyle: .title2)
        resultRow.spacing = 8
        resultRow.alignment = .center
        judgeRow.spacing = 10
        judgeRow.distribution = .fillEqually
        for (v, field) in [(stemView, ExerciseMark.stem), (passageView, ExerciseMark.passage)] { addMarkMenu(to: v, field: field) }
        TapToEdit.install(on: note.body) { [weak self] in self?.writeNote() }
        TapToEdit.install(on: draftView) { [weak self] in self?.writeAnswer() }
        for v in [metaLabel, passageButton, passageView, originalView, stemView, optionStack, blankStack, draftView, writeButton, submitButton,
                  resultRow, remarks, judgeRow, flipButton, feedback, mine, reference, explanation, note, noteButton, retryButton, mistakeButton] as [UIView] {
            stack.addArrangedSubview(v)
        }
        stack.axis = .vertical
        stack.spacing = 14
        stack.setCustomSpacing(20, after: remarks)
    }

    private func layoutColumn() {
        scroll.alwaysBounceVertical = true
        scroll.keyboardDismissMode = .interactive
        for v in [scroll, stack] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false }
        view.addSubview(scroll)
        scroll.addSubview(stack)
        // 键盘弹出来时让开；没有键盘时铺到底（工具条下面由系统的内边距管）
        view.keyboardLayoutGuide.usesBottomSafeArea = false
        let wide = stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40)
        wide.priority = .defaultHigh
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor), scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            // 左右贴安全区：平板上书库栏浮在内容上面，贴屏幕边的话左边一截被它盖住
            scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -28),
            stack.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            // 不超出屏幕是硬的：原题图自带的像素宽、长公式都不许把整列撑宽
            wide, stack.widthAnchor.constraint(lessThanOrEqualTo: scroll.frameLayoutGuide.widthAnchor, constant: -40),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 760),
        ])
        setContentScrollView(scroll)
        layoutPassageColumn()
    }

    private func layoutPassageColumn() {
        let safe = view.safeAreaLayoutGuide
        divider.backgroundColor = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(passageColumn)
        view.addSubview(divider)
        passageColumn.isHidden = true
        divider.isHidden = true
        stacked = [scroll.leadingAnchor.constraint(equalTo: safe.leadingAnchor)]
        split = [
            passageColumn.topAnchor.constraint(equalTo: view.topAnchor), passageColumn.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            passageColumn.leadingAnchor.constraint(equalTo: safe.leadingAnchor), passageColumn.widthAnchor.constraint(equalTo: safe.widthAnchor, multiplier: 0.5),
            divider.leadingAnchor.constraint(equalTo: passageColumn.trailingAnchor), divider.widthAnchor.constraint(equalToConstant: 0.5),
            divider.topAnchor.constraint(equalTo: safe.topAnchor), divider.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
        ]
        NSLayoutConstraint.activate(stacked)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if let e = deck.current, arrangePassage(e) { refreshPassage(e) }
    }

    /// 该并排还是叠着：看这道题有没有文章、眼下有多宽。换了版面返回 true。
    @discardableResult
    private func arrangePassage(_ e: Exercise) -> Bool {
        let want = e.payload.passage != nil && e.passageKey != nil && view.safeAreaLayoutGuide.layoutFrame.width >= PassageColumn.minWidth
        guard want != sideBySide else { return false }
        sideBySide = want
        if want { passageColumn.take([passageButton, passageView]) } else {
            stack.insertArrangedSubview(passageButton, at: 1)
            stack.insertArrangedSubview(passageView, at: 2)
        }
        passageColumn.isHidden = !want
        divider.isHidden = !want
        NSLayoutConstraint.deactivate(want ? stacked : split)
        NSLayoutConstraint.activate(want ? split : stacked)
        return true
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(false, animated: animated)
        navigationController?.setToolbarHidden(deck.items.isEmpty, animated: animated)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        pendingAutoNext = nil
        navigationController?.setToolbarHidden(true, animated: animated)
    }

    // MARK: 显示

    func show() {
        guard isViewLoaded else { return }
        guard let e = deck.current else { showEmpty(); return }
        contentUnavailableConfiguration = nil
        scroll.isHidden = false
        passageColumn.isHidden = !sideBySide
        divider.isHidden = !sideBySide
        if e.id != shownId {
            pendingAutoNext = nil
            picked = []
            shownAt = Date()
            if let s = sheetFor, s.id != e.id { sheetFor = nil; s.sheet.dismiss(animated: true) }   // 收起时它自己把写着的存下
            scroll.contentOffset.y = -scroll.adjustedContentInset.top
        }
        if e.id != shownId || e.payload != shownContent {
            shownId = e.id
            shownContent = e.payload
            stemView.markdown = e.payload.stem.trimmedEnd
            explanation.set(e.payload.explanation ?? "")
            buildOptions(e)
            buildBlanks(e)
        }
        refreshState()
    }

    private func showEmpty() {
        shownId = ""
        shownContent = nil
        scroll.isHidden = true
        passageColumn.isHidden = true
        divider.isHidden = true
        navigationController?.setToolbarHidden(true, animated: false)
        navigationItem.subtitle = nil
        starItem.isHidden = true
        var c = UIContentUnavailableConfiguration.empty()
        c.image = UIImage(systemName: deck.scope.symbolName)
        c.text = switch deck.filter {
        case .unanswered: L("You’ve done every question here.")
        case .lastWrong: L("No question here was wrong last time.")
        case .all: L("No exercises here yet. Ask the Agent to recognize the exercises in a PDF.")
        }
        if deck.filter != .all || deck.tagFilter != nil {
            c.button = .plain()
            c.button.title = L("Show All Questions")
            c.buttonProperties.primaryAction = UIAction { [deck] _ in
                deck.setTagFilter(nil)
                deck.setFilter(.all)
            }
        }
        contentUnavailableConfiguration = c
    }

    private func buildOptions(_ e: Exercise) {
        options.forEach { $0.removeFromSuperview() }
        options = !e.kind.isChoice ? [] : e.payload.options.map { o in
            let body = makeText()
            addMarkMenu(to: body, field: ExerciseMark.option(o.key))
            return ExerciseOptionView(option: o, multiple: e.kind == .multiple, body: body) { [weak self] in self?.toggle(o.key) }
        }
        options.forEach(optionStack.addArrangedSubview)
        optionStack.isHidden = options.isEmpty
    }

    /// 填空：一空一行。没交的草稿填回去。
    private func buildBlanks(_ e: Exercise) {
        blankStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let draft = deck.drafts[e.id]?.blanks ?? []
        blanks = (0..<(e.kind == .fill ? e.blankCount : 0)).map { i in
            let f = UITextField()
            f.borderStyle = .roundedRect
            f.font = .preferredFont(forTextStyle: .body)
            f.adjustsFontForContentSizeCategory = true
            f.autocorrectionType = .no
            f.autocapitalizationType = .none
            f.smartQuotesType = .no
            f.smartDashesType = .no
            f.text = draft.indices.contains(i) ? draft[i] : ""
            f.accessibilityLabel = String(format: L("Blank %d"), i + 1)
            f.returnKeyType = i + 1 < e.blankCount ? .next : .done
            f.addAction(UIAction { [weak self] _ in self?.blanksEdited() }, for: .editingChanged)
            f.addAction(UIAction { [weak self] _ in self?.blankReturned(i) }, for: .editingDidEndOnExit)
            return f
        }
        for (i, f) in blanks.enumerated() {
            let name = Self.label(.body)
            name.text = String(format: L("Blank %d"), i + 1)
            name.setContentHuggingPriority(.required, for: .horizontal)
            name.setContentCompressionResistancePriority(.required, for: .horizontal)
            let row = UIStackView(arrangedSubviews: [name, f])
            row.spacing = 10
            blankStack.addArrangedSubview(row)
        }
        blankStack.isHidden = blanks.isEmpty
    }

    /// 选中 / 判题结果 / 按钮：便宜的东西，正文不重排。
    func refreshState() {
        guard let e = deck.current else { return }
        let answer = deck.answer(for: e), judged = answer != nil
        refreshBars(e)
        refreshQuestion(e, answer: answer)
        refreshInputs(e, answer: answer)
        refreshResult(e, answer: answer)
        explanation.isHidden = !judged || (e.payload.explanation ?? "").isEmpty
        // 笔记同解析：判完才露出来（不然没做就看到答案了）
        note.set(e.note)
        note.isHidden = !judged || e.note.isEmpty
        noteButton.isHidden = !judged
        noteButton.configuration?.title = e.note.isEmpty ? L("Write Note") : L("Edit Note")
        retryButton.isHidden = !judged
        mistakeButton.isHidden = !e.wrong
        refreshMarks(e, judged: judged)
    }

    private func refreshBars(_ e: Exercise) {
        navigationItem.subtitle = "\(deck.index + 1) / \(deck.items.count)"
        starItem.isHidden = false
        starItem.title = e.starred ? L("Unstar") : L("Star")
        starItem.image = UIImage(systemName: e.starred ? "star.fill" : "star")
        prevItem.isEnabled = deck.index > 0
        nextItem.isEnabled = deck.index < deck.items.count - 1
        if view.window != nil, navigationController?.topViewController === self { navigationController?.setToolbarHidden(false, animated: false) }
    }

    /// 题头、文章、原题图、题干、选项。
    private func refreshQuestion(_ e: Exercise, answer: ExerciseDeck.Answer?) {
        metaLabel.text = ([e.headline(index: deck.index, count: deck.items.count)] + (e.tags.isEmpty ? [] : [Exercise.tagsTitle(e.tags)])).joined(separator: "\n")
        stemView.isHidden = e.payload.stem.isEmpty   // 完形填空的题一般没有题干
        refreshPassage(e)
        loadOriginal(e, show: originalShown[e.id] ?? e.payload.figure)
        let chosen = answer?.chosen ?? picked, truth = Set(e.payload.answer), known = answer?.correct != nil
        for o in options {
            o.show(selected: chosen.contains(o.key), locked: answer != nil,
                   mark: !known ? .none : truth.contains(o.key) ? .correct : chosen.contains(o.key) ? .wrong : .none)
        }
    }

    /// 填空的输入框、主观题的「写作答」、提交。
    private func refreshInputs(_ e: Exercise, answer: ExerciseDeck.Answer?) {
        let judged = answer != nil
        if e.kind == .fill {
            let matches = answer.map { e.blankMatches($0.response.blanks) } ?? []
            for (i, f) in blanks.enumerated() {
                if let a = answer { f.text = a.response.blanks.indices.contains(i) ? a.response.blanks[i] : "" }
                f.isEnabled = !judged
                let right = matches.indices.contains(i) && matches[i], wrong = !right && answer?.correct == false && e.hasAnswer
                let mark = UIImageView(image: right || wrong ? UIImage(systemName: right ? "checkmark.circle.fill" : "xmark.circle.fill") : nil)
                mark.tintColor = right ? .systemGreen : .systemRed
                f.rightView = mark
                f.rightViewMode = right || wrong ? .always : .never
                f.accessibilityValue = right ? L("Correct") : wrong ? L("Wrong") : nil
            }
        }
        let writing = e.kind == .subjective && !judged, draft = writing ? deck.drafts[e.id]?.text.trimmedEnd ?? "" : ""
        if draftView.markdown != draft { draftView.markdown = draft }
        draftView.isHidden = draft.isEmpty
        writeButton.isHidden = !writing
        writeButton.configuration?.title = draft.isEmpty ? L("Write Answer") : L("Continue Writing")
        submitButton.isHidden = judged || e.kind == .single || (writing && draft.isEmpty)
        submitButton.isEnabled = !currentResponse(e).isEmpty(e.kind)
        mine.set(judged && e.kind == .subjective ? answer?.response.text ?? "" : "")
        reference.set(judged ? e.referenceMarkdown ?? "" : "")
    }

    /// 图到了 / 换了：按图的比例撑开。
    func setOriginal(_ img: UIImage?) {
        originalView.image = img
        originalRatio?.isActive = false
        originalRatio = img.flatMap { i in
            i.size.width > 0 ? originalView.heightAnchor.constraint(equalTo: originalView.widthAnchor, multiplier: i.size.height / i.size.width) : nil
        }
        originalRatio?.priority = .init(999)
        originalRatio?.isActive = true
        originalView.isHidden = img == nil
    }

    // MARK: 文章（阅读理解 / 完形填空）

    private func refreshPassage(_ e: Exercise) {
        arrangePassage(e)
        guard let p = e.payload.passage, let key = e.passageKey else {
            passageButton.isHidden = true
            passageView.isHidden = true
            return
        }
        // 完形填空：做过的空接上选的词
        var filled: [String: String] = [:]
        for x in deck.items where p.kind == .cloze && x.passageKey == key {
            guard let b = x.payload.blank, let a = deck.answer(for: x) else { continue }
            let words = x.payload.options.filter { a.chosen.contains($0.key) }.map { Exercise.collapse($0.text) }
            if !words.isEmpty { filled[b] = words.joined(separator: " / ") }
        }
        let text = p.displayText(filled: filled).trimmedEnd
        if passageView.markdown != text { passageView.markdown = text }
        if passageFor != key {
            passageFor = key
            passageColumn.toTop()
        }
        let folded = !sideBySide && foldedPassages.contains(key)
        passageButton.isUserInteractionEnabled = !sideBySide   // 并排时只是标题，不用折叠
        passageButton.isHidden = false
        passageButton.configuration?.title = (p.title ?? "").isEmpty ? L("Passage") : p.title
        passageButton.configuration?.image = sideBySide ? nil : UIImage(systemName: folded ? "chevron.right" : "chevron.down")
        passageButton.configuration?.imagePadding = 6
        passageButton.configuration?.baseForegroundColor = sideBySide ? .label : nil
        passageButton.configuration?.contentInsets.leading = 0
        passageButton.accessibilityValue = sideBySide ? nil : folded ? L("Collapse") : L("Expand")
        passageView.isHidden = folded
    }

    private func togglePassage() {
        guard let e = deck.current, let key = e.passageKey else { return }
        if foldedPassages.remove(key) == nil { foldedPassages.insert(key) }
        refreshPassage(e)
    }

    // MARK: 小零件

    private func makeText() -> MarkdownStaticView {
        NoteText.makeView(workspace, compact: true) { [weak self] t in (self?.splitViewController as? WorkspaceSplitController)?.open(t) }
    }

    private func section(_ title: String) -> TitledText { TitledText(title: title, body: makeText()) }

    private static func label(_ style: UIFont.TextStyle) -> UILabel {
        let l = UILabel()
        l.font = .preferredFont(forTextStyle: style)
        l.adjustsFontForContentSizeCategory = true
        l.textColor = .label
        l.numberOfLines = 0
        return l
    }

    private static func column(_ spacing: CGFloat) -> UIStackView {
        let s = UIStackView()
        s.axis = .vertical
        s.spacing = spacing
        return s
    }

    private func button(_ title: String, _ symbol: String?, prominent: Bool = false, _ f: @escaping (ExerciseViewController) -> Void) -> UIButton {
        var c = prominent ? UIButton.Configuration.borderedProminent() : .bordered()
        c.title = title
        c.image = symbol.flatMap { UIImage(systemName: $0) }
        c.imagePadding = 6
        c.buttonSize = .large
        return UIButton(configuration: c, primaryAction: UIAction { [weak self] _ in if let self { f(self) } })
    }

    private func item(_ title: String, _ symbol: String, _ f: @escaping (ExerciseViewController) -> Void) -> UIBarButtonItem {
        UIBarButtonItem(title: title, image: UIImage(systemName: symbol), primaryAction: UIAction(title: title, image: UIImage(systemName: symbol)) { [weak self] _ in
            if let self { f(self) }
        })
    }
}

/// 一个小标题 + 一段排好版的字；没字就整块收起。
final class TitledText: UIStackView {
    let body: MarkdownStaticView

    init(title: String, body: MarkdownStaticView) {
        self.body = body
        super.init(frame: .zero)
        axis = .vertical
        spacing = 6
        let l = UILabel()
        l.text = title
        l.font = .preferredFont(forTextStyle: .headline)
        l.adjustsFontForContentSizeCategory = true
        l.accessibilityTraits = .header
        addArrangedSubview(l)
        addArrangedSubview(body)
    }

    required init(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    func set(_ text: String) {
        let t = text.trimmedEnd
        if body.markdown != t { body.markdown = t }
        isHidden = t.isEmpty
    }
}
