import AppKit
import Combine
import UniCore

/// 练习：一次一题（`EXERCISE-PLAN.md §4.2`）。
///
/// 题干 / 选项 / 解析走 Markdown 引擎只读渲染（`StaticMarkdownView`，带公式），其余全是标准控件。
/// 排版按 frame 手摆（`ExercisePracticeView+Layout.swift`）：正文按栏宽当场量高（`height(forWidth:)`）再摆，一遍排定；
/// 引擎后来报回高度变了（字体 / 外观改了）再整列重摆一次。
///
/// 填空 / 主观题（`EXERCISE-PLAN.md §11`）：选项那一块换成 `ExerciseFreeAnswerView`（填空的输入框、交卷后的作答与参考答案）；
/// 主观题作答时编辑区浮在练习页上（`answerCard`，`EXERCISE-PLAN.md §36`：边看题边写、可以收起），浮层由窗格放在草稿纸之上。
/// 交卷后程序判不了的由用户点「答对了 / 答错了」，或「让 Agent 批改」；判过的可以改判，后判的为准。
/// 演算写在这道题的草稿纸上（顶栏「草稿纸」开关，盖满练习区，`EXERCISE-PLAN.md §29`）。
///
/// 「上一题 / 下一题」在滚动区外面、钉在底部一条（用户 2026-10-27：「要固定位置，不能随着内容变化显示高度」——
/// 原先排在题目内容最后，每题高度不同，按钮跟着上下跳）。
///
/// 「答对自动下一题」（用户 2026-11-02 要的开关，`EXERCISE-PLAN.md §17`）：底部那条正中一个复选框，本机记住、默认关。
/// 开着时这一轮刚交的作答判为对（程序判对，或自己点「答对了」）→ 停一下让人看到绿勾 → 翻到下一题；判错停在这一题看解析。
///
/// 键盘：A~H 选、Return 提交 / 下一题、← → 上一题 / 下一题；填空 / 主观题 ⌘Return 提交。
///
/// 阅读理解 / 完形填空（`EXERCISE-PLAN.md §32`）：题目带文章时文章单独一栏（宽时在左、窄时在上），自己滚动；
/// 同一篇的几道题之间翻页文章不动。完形填空的空号可点（跳到那一空的题），当前这一空底色标出来，做过的空后面接上选的词。
/// 高亮：判完之后在题干 / 文章 / 选项上选中一段文字，右键「高亮」；「再做一次」时藏起来，这一次判完照旧显示。
@MainActor
final class ExercisePracticeView: NSView {
    let deck: ExerciseDeck
    private weak var workspace: WorkspaceManager?
    /// 「到 PDF 原页」（窗格那边接 `AppDelegate.showExerciseSource`）。
    var onOpenSource: (Exercise) -> Void = { _ in }
    /// 题号 / 作答变了（顶栏那行进度跟着刷）。
    var onChange: () -> Void = {}
    /// 这扇阅读窗口的 id（「让 Agent 批改」往这扇窗的 Agent 页发；拿不到 = 不显示那个按钮）。
    var agentWindow: () -> UUID? = { nil }

    let scroll = NSScrollView()
    let doc = FlippedView()
    let metaLabel = NSTextField(labelWithString: "")
    let starButton = NSButton()
    let tagsButton = NSButton()
    let originalButton = NSButton()
    let sourceButton = NSButton()
    /// 在 Agent 中引用这道题（`ACP-AGENT-PLAN.md §15`）：这扇窗能发给 Agent 时才显示。
    let referButton = NSButton()
    let stemView = StaticMarkdownView(text: "", fontSize: 16)
    let originalImage = NSImageView()
    /// 原题图下面：设置原题区域…（`ExerciseRegionPicker`，原题图显示着才有）。
    let regionButton = NSButton()
    var optionRows: [ExerciseOptionRow] = []
    let submitButton = NSButton()
    let resultIcon = NSImageView()
    let resultLabel = NSTextField(wrappingLabelWithString: "")
    /// 显示的是以前的作答时：那次是什么时候、一共做过几次。
    let historyNote = NSTextField(wrappingLabelWithString: "")
    let agentNote = NSTextField(wrappingLabelWithString: "")
    /// 书上的作答（从高亮 / 手写认出来的那一条）：判完才显示，免得先把对错剧透了。
    let markNote = NSTextField(wrappingLabelWithString: "")
    let explanationTitle = NSTextField(labelWithString: L("Explanation"))
    let explanationView = StaticMarkdownView(text: "", fontSize: 14)
    let retryButton = NSButton()
    let mistakeButton = NSButton()
    let prevButton = NSButton()
    let nextButton = NSButton()
    /// 底部那条（上一题 / 下一题）上沿的分隔线。
    let navLine = NSBox()
    /// 答对自动下一题（底部那条正中）。
    let autoNextBox = NSButton(checkboxWithTitle: L("Next When Right"), target: nil, action: nil)
    /// 等着自动翻页的那一次（换题 / 再做一次 / 关开关时作废）。
    /// 「答对自动下一题」排着的那一下；换题 / 再做一次 / 关开关时取消。
    private var pendingAutoNext: DispatchWorkItem? { willSet { pendingAutoNext?.cancel() } }
    let emptyLabel = NSTextField(wrappingLabelWithString: "")
    /// 填空 / 主观题的作答区（选择题时藏起来）。
    let freeView = ExerciseFreeAnswerView()
    /// 主观题的浮动作答框（只在主观题没交时露出来；窗格 `ExerciseTabView` 把它加在草稿纸之上并摆位）。
    let answerCard = ExerciseAnswerCard()
    private var deckWatch = Set<AnyCancellable>()
    /// 自己判：还没判时「答对了 / 答错了」，判过了「改判为…」。
    let rightButton = NSButton()
    let wrongButton = NSButton()
    let flipButton = NSButton()
    let askAgentButton = NSButton()
    /// Agent 批改的评语。
    let feedbackTitle = NSTextField(labelWithString: L("Agent Feedback"))
    let feedbackView = StaticMarkdownView(text: "", fontSize: 14)
    private var shownFeedback = ""
    /// 题目笔记（判完才显示，在解析下面，`EXERCISE-PLAN.md §12.1`）。
    let noteView = ExerciseNoteView()
    /// 阅读理解 / 完形填空的文章那一栏（`EXERCISE-PLAN.md §32`）。
    let passageScroll = NSScrollView()
    let passageDoc = FlippedView()
    let passageTitle = NSTextField(wrappingLabelWithString: "")
    let passageView = StaticMarkdownView(text: "", fontSize: 16)
    /// 文章那一栏与题目之间的分隔线。
    let passageLine = NSBox()
    /// 文章那一栏眼下显示的是哪一篇（换了一篇才滚回顶上）。
    private var shownPassage: String?

    /// 当前这道题正选着的（还没交）。
    private var picked: Set<String> = []
    /// 当前这道题从什么时候开始看的（记作答用时）。
    private var shownAt = Date()
    /// 当前显示的是哪一题、哪一版内容（内容没变就不重建选项，免得引擎白排一遍）。
    /// 🔴 别拿 `updatedAt` 认：收藏 / 移出错题本也会改它，那样点一下星标选项就整排重建、闪一下。
    private var shownId = ""
    private var shownContent: ExercisePayload?
    private var shownKind: ExerciseKind?
    /// 原题图开着吗（按题记：带图的题默认开）。
    private var originalShown: [String: Bool] = [:]
    private var originalFor = ""

    init(deck: ExerciseDeck, workspace: WorkspaceManager) {
        self.deck = deck
        self.workspace = workspace
        super.init(frame: .zero)
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true   // 「总是显示滚动条」时，题目不够一屏也别画一条（同日用户截图）
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        scroll.documentView = doc
        addSubview(scroll)

        setUpControls()
        setUpSubviews()
        setUpPassage()
        stemView.selectionMenu = { [weak self] r, at in self?.markMenu(field: ExerciseMark.stem, view: self?.stemView, r, at) ?? [] }
        passageView.selectionMenu = { [weak self] r, at in self?.markMenu(field: ExerciseMark.passage, view: self?.passageView, r, at) ?? [] }
        // 这一组变了（谁改的都一样：本机、平板、Agent、库里刷新）→ 露着就重画；藏着的（列表模式）切回来时再画
        deck.changes.sink { [weak self] _ in
            guard let self, !self.isHidden else { return }
            self.show()
        }.store(in: &deckWatch)
        show()
    }
    /// 题头按钮、结果与说明几行的字体、提交 / 再做 / 翻页 / 自己判等按钮。
    private func setUpControls() {
        metaLabel.font = .preferredFont(forTextStyle: .subheadline)
        metaLabel.textColor = .labelColor
        metaLabel.lineBreakMode = .byTruncatingTail
        setup(starButton, symbol: "star", title: L("Star"), action: #selector(toggleStar))
        setup(tagsButton, symbol: "tag", title: L("Tags"), action: #selector(editTags))
        setup(originalButton, symbol: "photo", title: L("Original"), action: #selector(toggleOriginal))
        setup(sourceButton, symbol: "doc.text.magnifyingglass", title: L("Open Page"), action: #selector(openSource))
        setup(referButton, symbol: "at", title: L("Reference in Agent"), action: #selector(referenceInAgent))
        setup(regionButton, symbol: "crop", title: L("Set Question Area…"), action: #selector(setRegion))
        regionButton.toolTip = L("Choose which part of the page Original shows, instead of the whole page. A question that runs onto the next page can have a box on each page.")
        regionButton.isHidden = true
        referButton.toolTip = L("Put this question into the Agent’s message box, so you can ask about it.")
        originalButton.setButtonType(.pushOnPushOff)
        originalImage.imageScaling = .scaleProportionallyDown
        originalImage.imageAlignment = .alignTopLeft
        // 不设 keyEquivalent：Return 由 `keyDown` 统一管（判完之后它是「下一题」）
        setup(submitButton, symbol: nil, title: L("Submit"), action: #selector(submit))
        resultLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        resultLabel.textColor = .labelColor
        historyNote.font = .preferredFont(forTextStyle: .callout)
        historyNote.textColor = .labelColor
        agentNote.font = .preferredFont(forTextStyle: .callout)
        agentNote.textColor = .labelColor
        markNote.font = .preferredFont(forTextStyle: .callout)
        markNote.textColor = .labelColor
        explanationTitle.font = .preferredFont(forTextStyle: .headline)
        explanationTitle.textColor = .labelColor
        setup(retryButton, symbol: "arrow.counterclockwise", title: L("Try Again"), action: #selector(retry))
        setup(mistakeButton, symbol: "xmark.bin", title: L("Remove from Mistakes"), action: #selector(toggleMistake))
        setup(prevButton, symbol: "chevron.left", title: L("Previous"), action: #selector(prev))
        setup(nextButton, symbol: "chevron.right", title: L("Next"), action: #selector(next))
        nextButton.imagePosition = .imageTrailing
        autoNextBox.state = Self.autoNext ? .on : .off
        autoNextBox.toolTip = L("When you get a question right, go on to the next one after a moment. Get it wrong and you stay to read the explanation.")
        autoNextBox.target = self
        autoNextBox.action = #selector(autoNextToggled)
        emptyLabel.alignment = .center
        emptyLabel.font = .preferredFont(forTextStyle: .body)
        emptyLabel.textColor = .labelColor
        setup(rightButton, symbol: "checkmark.circle", title: L("I Got It Right"), action: #selector(markRight))
        setup(wrongButton, symbol: "xmark.circle", title: L("I Got It Wrong"), action: #selector(markWrong))
        setup(flipButton, symbol: "arrow.left.arrow.right", title: "", action: #selector(flipVerdict))
        setup(askAgentButton, symbol: "sparkles", title: L("Ask the Agent to Grade"), action: #selector(askAgent))
        feedbackTitle.font = .preferredFont(forTextStyle: .headline)
        feedbackTitle.textColor = .labelColor
    }

    /// 输入区与笔记的回调，把各视图放进滚动区 / 底栏。
    private func setUpSubviews() {
        freeView.onHeightChange = { [weak self] in self?.needsLayout = true }
        freeView.onEdit = { [weak self] in self?.freeEdited() }
        freeView.onSubmit = { [weak self] in self?.submit() }
        answerCard.onEdit = { [weak self] in self?.freeEdited() }
        answerCard.onSubmit = { [weak self] in self?.submit() }
        answerCard.onEndEditing = { [weak self] in self?.takeFocus() }
        noteView.onHeightChange = { [weak self] in self?.needsLayout = true }
        noteView.onSave = { [weak self] id, text in self?.report { try self?.deck.setNote(id: id, text) } }
        noteView.onEndEditing = { [weak self] in self?.takeFocus() }
        for v in [metaLabel, starButton, tagsButton, originalButton, sourceButton, referButton, stemView, originalImage, regionButton, freeView, submitButton,
                  resultIcon, resultLabel, historyNote, rightButton, wrongButton, flipButton, askAgentButton,
                  feedbackTitle, feedbackView, agentNote, markNote, explanationTitle, explanationView, noteView,
                  retryButton, mistakeButton, emptyLabel] as [NSView] { doc.addSubview(v) }
        navLine.boxType = .separator
        for v in [navLine, prevButton, nextButton, autoNextBox] as [NSView] { addSubview(v) }
        for v in [stemView, explanationView, feedbackView] { v.onHeightChange = { [weak self] in self?.needsLayout = true } }
    }

    /// 阅读理解 / 完形填空的文章栏（默认藏着）。
    private func setUpPassage() {
        passageScroll.hasVerticalScroller = true
        passageScroll.autohidesScrollers = true
        passageScroll.drawsBackground = false
        passageScroll.automaticallyAdjustsContentInsets = false
        passageScroll.documentView = passageDoc
        passageTitle.font = .systemFont(ofSize: 17, weight: .semibold)
        passageTitle.textColor = .labelColor
        passageView.onHeightChange = { [weak self] in self?.needsLayout = true }
        passageView.openLink = { [weak self] link in
            guard let key = ExercisePassage.blankKey(fromLink: link) else { return false }
            self?.goBlank(key)
            return true
        }
        for v in [passageTitle, passageView] as [NSView] { passageDoc.addSubview(v) }
        passageLine.boxType = .separator
        for v in [passageScroll, passageLine] as [NSView] { v.isHidden = true; addSubview(v) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    private func setup(_ b: NSButton, symbol: String?, title: String, action: Selector) {
        b.bezelStyle = .push
        b.title = title
        if let symbol { b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil); b.imagePosition = .imageLeading }
        b.target = self
        b.action = action
        b.contentTintColor = .labelColor
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { DispatchQueue.main.async { [weak self] in self?.takeFocus() } }
    }

    func takeFocus() { window?.makeFirstResponder(self) }

    /// 点空白处把键盘焦点拿回来：点过题干（引擎的文本视图可以划选）之后，A~H / 方向键会落到那个文本视图上。
    override func mouseDown(with event: NSEvent) { takeFocus() }

    // MARK: - 显示一题

    /// 库里变了 / 换题了：按 `deck` 的现状重画。内容没变的题不重建选项（引擎排一次不便宜）。
    func show() {
        guard let e = deck.current else {
            shownId = ""; shownContent = nil; shownKind = nil
            noteView.commit()
            for v in doc.subviews { v.isHidden = v !== emptyLabel }
            for v in [navLine, prevButton, nextButton, autoNextBox, passageScroll, passageLine] as [NSView] { v.isHidden = true }
            syncAnswerCard()
            shownPassage = nil
            switch deck.filter {
            case .unanswered: emptyLabel.stringValue = L("You’ve done every question here.")
            case .lastWrong: emptyLabel.stringValue = L("No question here was wrong last time.")
            case .all: emptyLabel.stringValue = L("No exercises here yet. Ask the Agent to recognize the exercises in a PDF.")
            }
            needsLayout = true
            onChange()
            return
        }
        for v in doc.subviews { v.isHidden = false }
        for v in [navLine, prevButton, nextButton, autoNextBox] as [NSView] { v.isHidden = false }
        emptyLabel.isHidden = true
        if e.id != shownId {
            pendingAutoNext = nil
            picked = []
            shownAt = Date()
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        if e.id != shownId || e.payload != shownContent || e.kind != shownKind {
            shownId = e.id; shownContent = e.payload; shownKind = e.kind
            stemView.update(text: e.payload.stem)
            explanationView.update(text: e.payload.explanation ?? "")
            rebuildOptions(e)
            beginAnswer(e)
        }
        refreshState()
    }

    /// 换题：填空的输入框 / 主观题的浮动作答框换上这道题（有草稿就填回去）。选择题没有输入控件。
    private func beginAnswer(_ e: Exercise) {
        guard !e.kind.isChoice else { return }
        freeView.begin(e, draft: deck.drafts[e.id])
        if e.kind == .subjective {
            let no = e.number.isEmpty ? String(deck.index + 1) : e.number
            answerCard.begin(title: String(format: L("Answer · Question %@"), no), draft: deck.drafts[e.id]?.text ?? "")
        }
    }

    /// 现在写着的作答：主观题在浮动作答框里，填空在作答区里。
    private func currentResponse(_ e: Exercise) -> ExerciseResponse {
        e.kind == .subjective ? ExerciseResponse(text: answerCard.text) : freeView.response
    }

    /// 浮动作答框露不露：主观题、还没交、练习页露着。
    private func syncAnswerCard() {
        let e = deck.current
        answerCard.isHidden = isHidden || e?.kind != .subjective || e.map { deck.answer(for: $0) != nil } ?? true
    }

    override var isHidden: Bool { didSet { if oldValue != isHidden { syncAnswerCard() } } }

    private func rebuildOptions(_ e: Exercise) {
        for r in optionRows { r.removeFromSuperview() }
        guard e.kind.isChoice else { optionRows = []; return }
        optionRows = e.payload.options.map { o in
            let r = ExerciseOptionRow(key: o.key, text: o.text, multiple: e.kind == .multiple)
            r.onToggle = { [weak self] in self?.toggle(o.key) }
            r.onHeightChange = { [weak self] in self?.needsLayout = true }
            let field = ExerciseMark.option(o.key)
            r.body.selectionMenu = { [weak self, weak r] range, at in
                self?.markMenu(field: field, view: r?.body, range, at) ?? []
            }
            doc.addSubview(r)
            return r
        }
    }

    /// 选中态 / 判题结果 / 按钮这些便宜的东西（不碰引擎）。
    private func refreshState() {
        guard let e = deck.current else { return }
        let answer = deck.answer(for: e)
        let judged = answer != nil
        let free = !e.kind.isChoice
        refreshHeader(e)
        refreshOptions(e, answer: answer)
        refreshInputs(e, answer: answer, free: free)
        refreshResult(e, answer: answer, free: free)
        refreshNotes(e, answer: answer, free: free)
        let hasExplanation = !(e.payload.explanation ?? "").isEmpty
        explanationTitle.isHidden = !(judged && hasExplanation)
        explanationView.isHidden = !(judged && hasExplanation)
        // 笔记同解析，判完才显示（「再做一次」后又藏起来：写着的先存下）
        if !judged { noteView.commit() }
        noteView.show(note: e.note, exerciseId: e.id)
        noteView.isHidden = !judged
        retryButton.isHidden = !judged
        mistakeButton.isHidden = !e.wrong
        prevButton.isEnabled = deck.index > 0
        nextButton.isEnabled = deck.index < deck.items.count - 1
        refreshPassage(e)
        refreshHighlights(e, judged: judged)
        needsLayout = true
        onChange()
    }

    /// 题头一行：题干显隐、第几题、收藏 / 标签 / 原题 / 引用这几枚按钮。
    private func refreshHeader(_ e: Exercise) {
        stemView.isHidden = e.payload.stem.isEmpty   // 完形填空的题一般没有题干
        metaLabel.stringValue = e.headline(index: deck.index, count: deck.items.count)
        metaLabel.toolTip = e.chapter.isEmpty ? nil : ExerciseChapter.display(e.chapter)
        starButton.image = NSImage(systemSymbolName: e.starred ? "star.fill" : "star", accessibilityDescription: nil)
        starButton.title = e.starred ? L("Starred") : L("Star")
        tagsButton.title = e.tags.isEmpty ? L("Tags") : Exercise.tagsTitle(e.tags)
        tagsButton.toolTip = e.tags.isEmpty ? L("Add tags to this question, such as Past Paper") : e.tags.joined(separator: "\n")
        sourceButton.isEnabled = e.documentId != nil && e.page != nil
        referButton.isHidden = agentWindow().map { AgentPanelModel.shared.canAttach(from: $0) } != true
        originalButton.isEnabled = e.documentId != nil && e.page != nil
        let showOriginal = originalShown[e.id] ?? e.payload.figure
        originalButton.state = showOriginal ? .on : .off
        loadOriginal(e, show: showOriginal)

    }

    /// 选项：选中、交过就锁、判过的标对错。
    private func refreshOptions(_ e: Exercise, answer: ExerciseDeck.Answer?) {
        let judged = answer != nil
        let chosen = answer?.chosen ?? picked
        let truth = Set(e.payload.answer)
        for r in optionRows {
            r.isSelected = chosen.contains(r.key)
            r.isLocked = judged
            if judged, answer?.correct != nil {
                r.mark = truth.contains(r.key) ? .correct : (chosen.contains(r.key) ? .wrong : .none)
            } else {
                r.mark = .none
            }
        }
    }

    /// 输入区与提交按钮：填空 / 主观题交过锁住显示作答、没交的照常输入；选择题没有输入控件。
    private func refreshInputs(_ e: Exercise, answer: ExerciseDeck.Answer?, free: Bool) {
        let judged = answer != nil
        let floating = e.kind == .subjective && !judged   // 主观题没交：编辑区和「提交」在浮动作答框里
        // 选择题没有输入控件（演算写在这道题的草稿纸上，`EXERCISE-PLAN.md §29`）；主观题没交时题目下面也不占地方
        freeView.isHidden = !free || floating
        // 交过的锁住显示作答，没交的照常输入（「再做一次」后从锁着变回来：换上草稿）
        if free, let a = answer {
            freeView.showAnswered(e, answer: a)
            if e.kind == .subjective, !answerCard.isLocked { answerCard.lock() }
        } else if free, freeView.isLocked || (e.kind == .subjective && answerCard.isLocked) {
            beginAnswer(e)
        }
        syncAnswerCard()
        submitButton.isHidden = judged || e.kind == .single || floating
        submitButton.isEnabled = free ? !currentResponse(e).isEmpty(e.kind) : !picked.isEmpty
        answerCard.setSubmitEnabled(floating && !currentResponse(e).isEmpty(e.kind))
        // 填空 / 主观题打字时 Return 是换行 / 下一空，提交用 ⌘Return；选择题的 Return 由 `keyDown` 管
        submitButton.keyEquivalent = free && !judged && !floating ? "\r" : ""   // 主观题的 ⌘Return 归浮动作答框的「提交」
        submitButton.keyEquivalentModifierMask = free ? .command : []

    }

    /// 判题结果那行、自己判 / 改判 / 让 Agent 批改的按钮、评语。
    private func refreshResult(_ e: Exercise, answer: ExerciseDeck.Answer?, free: Bool) {
        let judged = answer != nil
        resultIcon.isHidden = !judged
        resultLabel.isHidden = !judged
        if let a = answer {
            switch a.correct {
            case true?:
                resultIcon.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
                resultIcon.contentTintColor = .systemGreen
            case false?:
                resultIcon.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil)
                resultIcon.contentTintColor = .systemRed
            case nil:
                resultIcon.image = NSImage(systemSymbolName: "questionmark.circle", accessibilityDescription: nil)
                resultIcon.contentTintColor = .labelColor
            }
            resultLabel.stringValue = a.resultText(for: e)
        }
        // 自己判 / 改判 / 让 Agent 批改（只有填空 / 主观题；后判的为准）
        let canJudge = free && answer?.attemptId != nil
        rightButton.isHidden = !(canJudge && answer?.correct == nil)
        wrongButton.isHidden = rightButton.isHidden
        flipButton.isHidden = !(canJudge && answer?.correct != nil)
        flipButton.title = answer?.correct == true ? L("Mark as Wrong") : L("Mark as Right")
        askAgentButton.isHidden = !(canJudge && agentWindow().map { AgentPanelModel.shared.canAttach(from: $0) } == true)
        let feedback = answer?.attemptId.map(deck.feedback(attemptId:)) ?? ""   // 评语在库里那条上：deck 记着，不每次刷新都查库
        if feedback != shownFeedback { shownFeedback = feedback; feedbackView.update(text: feedback) }
        feedbackTitle.isHidden = feedback.isEmpty
        feedbackView.isHidden = feedback.isEmpty
    }

    /// 结果下面的几行说明：做过几次、答案是 Agent 算的、书上写过的作答。
    private func refreshNotes(_ e: Exercise, answer: ExerciseDeck.Answer?, free: Bool) {
        let judged = answer != nil
        let stat = deck.stats[e.id]
        if case .practiced(let at)? = answer?.earlier {
            let counts = String(format: L("%d tries, %d right"), stat?.attempts ?? 0, stat?.correct ?? 0)
            historyNote.stringValue = at.map { Self.whenFormatter.string(from: $0) + " · " + counts } ?? counts
            historyNote.isHidden = false
        } else {
            historyNote.isHidden = true
        }
        agentNote.isHidden = !(judged && e.answerFromAgent)
        agentNote.stringValue = L("The answer was worked out by the Agent and has not been checked against the book.")
        // 显示的就是书上那条时，结果那行已经说了，不重复
        if judged, answer?.earlier != .book, let m = stat?.markedAnswer {
            let verdict: String
            switch stat?.markedCorrect {
            case true?: verdict = L("right")
            case false?: verdict = L("wrong")
            case nil: verdict = L("not judged")
            }
            markNote.stringValue = free
                ? String(format: L("In the book you wrote: %@ (%@)."),
                         ExerciseResponse.decode(e.kind, answer: m).summary(e.kind), verdict)
                : String(format: L("In the book you chose %@ (%@)."), m, verdict)
            markNote.isHidden = false
        } else {
            markNote.isHidden = true
        }
    }

    // MARK: - 文章 / 高亮（`EXERCISE-PLAN.md §32`）

    /// 高亮的底色（用户划的）与完形填空当前那一空的底色。
    private static let markColor = NSColor.systemYellow.withAlphaComponent(0.4)
    private static let blankColor = NSColor.controlAccentColor.withAlphaComponent(0.28)

    /// 文章那一栏：这道题带文章就显示，完形填空做过的空接上选的词。
    private func refreshPassage(_ e: Exercise) {
        guard let p = e.payload.passage, let key = e.passageKey else {
            passageScroll.isHidden = true
            passageLine.isHidden = true
            shownPassage = nil
            return
        }
        passageScroll.isHidden = false
        passageLine.isHidden = false
        var filled: [String: String] = [:]
        if p.kind == .cloze {
            for x in deck.items where x.passageKey == key {
                guard let b = x.payload.blank, let a = deck.answer(for: x) else { continue }
                let words = x.payload.options.filter { a.chosen.contains($0.key) }.map { Exercise.collapse($0.text) }
                if !words.isEmpty { filled[b] = words.joined(separator: " / ") }
            }
        }
        passageTitle.stringValue = p.title ?? ""
        passageTitle.isHidden = (p.title ?? "").isEmpty
        passageView.update(text: p.displayText(filled: filled))
        if shownPassage != key {
            shownPassage = key
            passageScroll.contentView.scroll(to: .zero)
            passageScroll.reflectScrolledClipView(passageScroll.contentView)
        }
    }

    /// 高亮：判完才显示这道题自己的那些；完形填空的当前那一空一直标着。
    private func refreshHighlights(_ e: Exercise, judged: Bool) {
        func marks(_ field: String) -> [StaticMarkdownView.Highlight] {
            guard judged else { return [] }
            return e.marks.filter { $0.field == field }.map { .init(text: $0.text, nth: $0.nth, color: Self.markColor) }
        }
        stemView.highlights = marks(ExerciseMark.stem)
        var ph = marks(ExerciseMark.passage)
        if let b = e.payload.blank { ph.append(.init(text: ExercisePassage.blankLabel(b), nth: 0, color: Self.blankColor)) }
        passageView.highlights = ph
        for r in optionRows { r.body.highlights = marks(ExerciseMark.option(r.key)) }
    }

    /// 右键一段文字的菜单：判完的题才能高亮 / 去掉高亮；「复制题目」一直有（`ExerciseCopy`）。
    private func markMenu(field: String, view: StaticMarkdownView?, _ range: NSRange, _ at: Int?) -> [NSMenuItem] {
        let highlights = highlightMenu(field: field, view: view, range, at)
        return highlights.isEmpty ? copyMenuItems() : highlights + [.separator()] + copyMenuItems()
    }

    private func highlightMenu(field: String, view: StaticMarkdownView?, _ range: NSRange, _ at: Int?) -> [NSMenuItem] {
        guard let view, let e = deck.current, deck.answer(for: e) != nil else { return [] }
        let plain = view.plainText
        var items: [NSMenuItem] = []
        let mine = e.marks.filter { $0.field == field }
        // 点在已有的高亮上（或选中的范围和它重叠）→ 可以去掉
        let hits = mine.filter { m in
            guard let r = ExerciseMark.locate(m.text, nth: m.nth, in: plain) else { return false }
            if let at, NSLocationInRange(at, r) { return true }
            return range.location != NSNotFound && NSIntersectionRange(r, range).length > 0
        }
        if range.location != NSNotFound, let m = ExerciseMark.make(field: field, range: range, in: plain),
           !mine.contains(m) {
            items.append(ClosureMenuItem(L("Highlight")) { [weak self] in self?.setMarks(e.id, e.marks + [m]) })
        }
        if !hits.isEmpty {
            items.append(ClosureMenuItem(L("Remove Highlight")) { [weak self] in
                self?.setMarks(e.id, e.marks.filter { !hits.contains($0) })
            })
        }
        return items
    }

    // MARK: - 复制（`EXERCISE-PLAN.md §34`）

    private func copyMenuItems() -> [NSMenuItem] {
        guard let e = deck.current else { return [] }
        return [ExerciseCopy.menuItem([e])]
    }

    /// 空白处右键（文字上的右键由各块自己的菜单接，见 `markMenu`）。
    override func menu(for event: NSEvent) -> NSMenu? {
        let items = copyMenuItems()
        guard !items.isEmpty else { return nil }
        let m = NSMenu()
        items.forEach(m.addItem)
        return m
    }

    /// ⌘C（键盘焦点在练习页本身、没有选中文字时）：复制题目（不带答案）。选中了题干里的字时焦点在那个文本视图上，照旧复制选中的字。
    @objc func copy(_ sender: Any?) {
        guard let e = deck.current else { NSSound.beep(); return }
        ExerciseCopy.copy([e])
    }

    private func setMarks(_ id: String, _ marks: [ExerciseMark]) {
        report { try deck.setMarks(id: id, marks) }   // 库变了 → 题组自己刷 → show() → 高亮跟着换
        takeFocus()
    }

    /// 写库没做成：在这扇窗口上说原因（清理方案 P0-7）。
    private func report(_ body: () throws -> Void) {
        do { try body() } catch { Alerts.report(error, in: window) }
    }

    /// 点了文章里的空号：跳到填那一空的题（同一篇文章里）。
    private func goBlank(_ key: String) {
        guard let e = deck.current, let pk = e.passageKey,
              let i = deck.items.firstIndex(where: { $0.passageKey == pk && $0.payload.blank == key }) else { return }
        go(i)
        takeFocus()
    }

    /// 「上次作答」那次的时间：今天 / 昨天用相对说法。
    private static let whenFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()

    // MARK: - 原题图

    private func loadOriginal(_ e: Exercise, show: Bool) {
        originalImage.isHidden = !show
        regionButton.isHidden = !show
        guard show, let ws = workspace else { return }
        // 要渲的那几段（文件 / 页 / 框 / 扫描页对齐）就是判断要不要重出的依据：键同 `ExerciseOriginal` 的缓存（P0-13，原来自己拼的键不含对齐）
        guard let src = ExerciseOriginal.source(for: e, workspace: ws) else {
            originalImage.isHidden = true; regionButton.isHidden = true; originalFor = ""
            return
        }
        let want = "\(e.id)|\(src.path)#\(src.cacheKey)"
        guard originalFor != want else { return }
        originalFor = want
        originalImage.image = nil
        let px = Int(min(1600, max(600, columnWidth * 2)))
        ExerciseOriginal.image(src, pixelWidth: px) { [weak self] img in
            guard let self, self.originalFor == want else { return }
            self.originalImage.image = img
            // 渲不出来（文件不在了）就别留一块空框；按钮仍可以再点一次重试
            if img == nil { self.originalImage.isHidden = true; self.regionButton.isHidden = true; self.originalFor = "" }
            self.needsLayout = true
        }
    }

    // MARK: - 操作

    private func toggle(_ key: String) {
        guard let e = deck.current, deck.answer(for: e) == nil else { return }
        takeFocus()
        if e.kind == .single {
            picked = [key]
            refreshState()
            submit()
        } else {
            if picked.contains(key) { picked.remove(key) } else { picked.insert(key) }
            refreshState()
        }
    }

    @objc private func submit() {
        guard let e = deck.current, deck.answer(for: e) == nil else { return }
        let ms = Int(Date().timeIntervalSince(shownAt) * 1000)
        do {
            if e.kind.isChoice {
                guard !picked.isEmpty else { return }
                try deck.submit(ExerciseResponse(keys: picked), elapsedMs: ms)
                picked = []
            } else {
                let r = currentResponse(e)
                guard !r.isEmpty(e.kind) else { return }
                try deck.submit(r, elapsedMs: ms)
                takeFocus()   // 交了之后输入框锁住，键盘交回给练习页（← → / Return 下一题）
            }
        } catch {
            Alerts.report(error, in: window)   // 作答没记进库：这一题仍算没答，选的 / 写的都还在
            return
        }
        refreshState()
        scheduleAutoNext(e)
    }

    /// 填空 / 主观题输入变了：存草稿（翻走再回来、退出重开都还在，本机存盘 `ExerciseDraftStore`），「提交」能不能点跟着变。
    private func freeEdited() {
        guard let e = deck.current, deck.answer(for: e) == nil else { return }
        let r = currentResponse(e)
        deck.drafts[e.id] = r.isEmpty(e.kind) ? nil : r
        submitButton.isEnabled = !r.isEmpty(e.kind)
        answerCard.setSubmitEnabled(!r.isEmpty(e.kind))
    }

    @objc private func markRight() {
        judgeCurrent(true)
        if let e = deck.current { scheduleAutoNext(e) }
    }
    @objc private func markWrong() { judgeCurrent(false) }

    @objc private func flipVerdict() {
        guard let e = deck.current, let c = deck.answer(for: e)?.correct else { return }
        judgeCurrent(!c)
    }

    private func judgeCurrent(_ correct: Bool) {
        guard let e = deck.current else { return }
        report { try deck.judge(e, correct: correct) }   // 判错进错题本；库变了 → 题组自己刷 → show()
        refreshState()
    }

    /// 让 Agent 批改：把题号这句话放进这扇窗 Agent 页的输入框（这道题的草稿纸附成图片），题目与作答的 id 放进隐藏说明，用户点发送。
    /// Agent 按说明用 `list_exercise_attempts` 读作答、`grade_exercise_attempts` 写回对错与评语（`EXERCISE-PLAN.md §11.4`）。
    @objc private func askAgent() {
        guard let e = deck.current, let a = deck.answer(for: e), let aid = a.attemptId, let win = agentWindow() else { return }
        var images: [AgentImage] = []
        if let ws = workspace, let png = ExerciseScratchHost.png(exerciseId: e.id, workspace: ws, pixelWidth: 1200)?.data {
            images.append(AgentImage(data: png, mimeType: "image/png", caption: L("Scratch paper"),
                                     note: "the user's scratch paper (handwritten working) for exercise \(e.id) (attempt_id \(aid))"))
        }
        let text = String(format: L("Please grade my answer to this question (%@): say whether it is right and what to improve."), e.label)
        let note = AgentSentContext.Marker.grading + " exercise_id \(e.id), attempt_id \(aid). "
            + "Read the question, the reference answer and the user's answer with list_exercise_attempts (exercise_ids: [\"\(e.id)\"]); "
            + "the user's handwritten working is on the question's scratch paper (render_exercise_answer). Then save the verdict and feedback with "
            + "grade_exercise_attempts — it replaces any verdict the user gave themselves."
        let name = AgentPanelModel.shared.agentName(for: win)
        if !AgentPanelModel.shared.prepare(text: text, note: note, images: images, from: win) {
            let alert = NSAlert()
            alert.messageText = String(format: L("%@ is not available."), name)
            Alerts.present(alert, in: window)
        }
    }

    /// 设置原题区域：整页上框一块，存进这道题（`EXERCISE-PLAN.md §25`）；存完原题图按新框重渲（`loadOriginal` 认框）。
    @objc private func setRegion() {
        guard let e = deck.current, let ws = workspace, let win = window else { return }
        Self.pickRegion(e, deck: deck, workspace: ws, on: win)
    }

    /// 列表右键也走这里。
    static func pickRegion(_ e: Exercise, deck: ExerciseDeck, workspace ws: WorkspaceManager, on win: NSWindow) {
        ExerciseRegionPicker.present(on: win, exercise: e, workspace: ws) { [weak deck, weak win] region, next, skip in
            do { try deck?.setRegion(id: e.id, region, next: next, skip: skip) } catch { Alerts.report(error, in: win) }
        }
    }

    @objc private func referenceInAgent() {
        guard let e = deck.current, let ws = workspace, let win = agentWindow() else { return }
        Self.reference([e], in: ws, from: win, sheetOn: window)
    }

    /// 几道题插进这扇窗 Agent 输入框的光标处（`@书名 · 第 N 页 · 题号 X`），发送时照 `@` 选的一样附上说明
    /// （`AgentMention.exercise`：只给位置和 exercise_id，题目内容 Agent 自己经 MCP 读）。列表右键也走这里。
    static func reference(_ items: [Exercise], in ws: WorkspaceManager, from win: UUID, sheetOn window: NSWindow?) {
        let ms = items.map { AgentMention.exercise($0, in: ws) }
        guard !ms.isEmpty, !AgentPanelModel.shared.reference(ms, from: win) else { return }
        let a = NSAlert()
        a.messageText = String(format: L("%@ is not available."), AgentPanelModel.shared.agentName(for: win))
        Alerts.present(a, in: window)
    }

    @objc private func retry() {
        pendingAutoNext = nil
        deck.retry()
        picked = []
        shownAt = Date()
        refreshState()
    }

    /// 批量重做之后（`deck.index` 已由调用方挪好）：当前题从头计时、清掉没交的勾选再重画。
    func restart() {
        pendingAutoNext = nil
        picked = []
        shownAt = Date()
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        show()
    }

    @objc private func toggleStar() {
        guard let e = deck.current else { return }
        deck.setStarred(e, !e.starred)   // 库变了 → 题组自己刷 → `changes` → show()
    }

    @objc private func editTags() {
        guard let e = deck.current, let win = window else { return }
        ExerciseTagEditor.present(on: win, kind: .edit, count: 1, current: e.tags, suggestions: deck.availableTags) { [weak self] tags in
            self?.report { try self?.deck.setTags(ids: [e.id], tags, mode: .replace) }
            self?.takeFocus()
        }
    }

    @objc private func toggleMistake() {
        guard let e = deck.current, e.wrong else { return }
        deck.setWrong(e, false)
    }

    @objc private func toggleOriginal() {
        guard let e = deck.current else { return }
        originalShown[e.id] = !(originalShown[e.id] ?? e.payload.figure)
        refreshState()
    }

    @objc private func openSource() {
        guard let e = deck.current else { return }
        onOpenSource(e)
    }

    @objc func prev() { go(deck.index - 1) }
    @objc func next() { go(deck.index + 1) }

    func go(_ i: Int) {
        guard deck.items.indices.contains(i), i != deck.index else { return }
        pendingAutoNext = nil
        deck.go(to: i)   // → `changes` → `show()`
    }

    // MARK: - 答对自动下一题

    private static let autoNextKey = "exerciseAutoNext"
    /// 本机记住（同一台 Mac 上各个习题标签共用）。
    static var autoNext: Bool {
        get { UserDefaults.standard.bool(forKey: autoNextKey) }
        set { UserDefaults.standard.set(newValue, forKey: autoNextKey) }
    }
    /// 判对之后停多久再翻：够看清绿勾，又不至于等得不耐烦。
    private static let autoNextDelay: TimeInterval = 0.8

    @objc private func autoNextToggled() {
        Self.autoNext = autoNextBox.state == .on
        if !Self.autoNext { pendingAutoNext = nil }
        takeFocus()
    }

    /// 这一轮刚交的 `e` 判为对 → 过一会儿翻到下一题。到时候再核一遍：开关还开着、还停在这道题、
    /// 显示的仍是这一轮答对的那次（没点「再做一次」、没改判），且不是最后一题。
    private func scheduleAutoNext(_ e: Exercise) {
        guard Self.autoNext, isRight(e) else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingAutoNext = nil
            guard Self.autoNext, self.window != nil, !self.isHidden, let cur = self.deck.current, cur.id == e.id,
                  self.isRight(cur) else { return }
            self.go(self.deck.index + 1)
        }
        pendingAutoNext = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.autoNextDelay, execute: work)
    }

    /// 眼下显示的是这一轮答的、而且判为对。
    private func isRight(_ e: Exercise) -> Bool {
        guard let a = deck.answer(for: e) else { return false }
        return a.earlier == nil && a.correct == true
    }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .control, .option])
        guard mods.isEmpty else { super.keyDown(with: event); return }
        switch event.keyCode {
        case 123: prev(); return                       // ←
        case 124: next(); return                       // →
        case 36, 76:                                   // Return / Enter
            if let e = deck.current, deck.answer(for: e) != nil { next() } else { submit() }
            return
        default: break
        }
        if let ch = event.charactersIgnoringModifiers?.uppercased(), ch.count == 1,
           optionRows.contains(where: { $0.key == ch }) {
            toggle(ch)
            return
        }
        super.keyDown(with: event)
    }

    // MARK: - 排版

    private var columnWidth: CGFloat { max(280, min(760, bounds.width - 48)) }

    /// 底部那条（上一题 / 下一题）的高度。
    static let navHeight: CGFloat = 52

    /// 带文章的题：总宽不小于这个时文章在左、题目在右，否则文章在上。
    static let splitMinWidth: CGFloat = 820

    override func layout() {
        super.layout()
        layoutContent()   // 按 frame 手摆，分段写在 `ExercisePracticeView+Layout.swift`
    }

}

#if DEBUG
extension ExercisePracticeView {
    /// 界面测试：在题干上选中一段后右键的菜单项（同题干那块的右键菜单）。
    func selfTestStemMenu(selecting range: NSRange) -> [NSMenuItem] {
        markMenu(field: ExerciseMark.stem, view: stemView, range, nil)
    }
}
#endif
