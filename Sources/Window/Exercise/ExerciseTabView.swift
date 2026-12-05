import AppKit
import Combine
import UniCore

/// 一个习题标签在阅读窗格里的样子（`EXERCISE-PLAN.md §4.2`）：顶上一条（进度 + 全部重做 + 重做上次做错的 +
/// 只看没做过 + 「练习 / 列表」），下面是练习页或列表页。窗格切标签时整个拆掉重建，练到哪了在 `ExerciseDeck.shared` 里。
/// 范围名不在这一条里写：窗口标题已经是它（`DocTabModel` 把它写进 `session.title`），再写一遍就重复了（用户 2026-10-11 指出）。
@MainActor
final class ExerciseTabView: NSView {
    let scope: ExerciseScope
    private let workspace: WorkspaceManager
    private let deck: ExerciseDeck
    /// 「到 PDF 原页」（窗格接 `AppDelegate.showDocument` + 跳页）。
    var onOpenSource: (Exercise) -> Void = { _ in }
    /// 这扇窗的 id（练习页「让 Agent 批改」、引用某一道题到 Agent 用，窗格设）。
    var agentWindow: () -> UUID? = { nil }
    /// 顶部让开工具栏的高度（由窗格设）。
    var topInset: CGFloat = 0 { didSet { if topInset != oldValue { needsLayout = true } } }
    /// 底部要让出的高度（原先给底下浮着的标签栏；2026-11-28 起恒为 0，窗格不再设）：练习页的「上一题 / 下一题」摆在它上面。
    var bottomInset: CGFloat = 0 {
        didSet {
            guard bottomInset != oldValue else { return }
            practice.bottomInset = bottomInset
            list.bottomInset = bottomInset
        }
    }

    private let header = NSVisualEffectView()
    private let progressLabel = NSTextField(labelWithString: "")
    private let modeControl = NSSegmentedControl(labels: [L("Practice"), L("List")], trackingMode: .selectOne,
                                                 target: nil, action: nil)
    /// 只看没做过（开关，按下时高亮）。「哪一组题」都在侧栏里选，这里只管做题进度；错题本那一支不显示
    /// （错题都做过，`ExerciseDeck.offersUnansweredFilter`）。
    private let unansweredButton = NSButton()
    /// 全部重做（用户 2026-10-11 要的批量重做）：当前这一组（范围 + 筛选）显示着作答的题都当没答过，从第一题练起。
    /// 开着「重做上次做错的」时 = 按此刻的结果再挑一遍上次做错的（这一轮答对的不拉回来）。
    private let redoAllButton = NSButton()
    /// 重做上次做错的（开关，用户 2026-10-27 要的）：只留上一次结果是错的题，这一轮都重新作答；答对一次下次就不在了。
    /// 与「只看没做过」至多开一个（同一个 `ExerciseDeck.filter`）；哪一组都有，错题本里正好挑出还没做对的。
    private let lastWrongButton = NSButton()
    /// 按标签筛（这一组里有标签才显示）：「全部标签」+ 出现过的每个标签。
    private let tagPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let separator = NSBox()
    /// 草稿纸（开关，按下 = 这道题的草稿纸盖在练习页上，`EXERCISE-PLAN.md §29`；同 PDF 上开草稿纸：平时不显示，关了回到题目）。
    private let scratchButton = NSButton()
    private let scratch: ExerciseScratchPane
    /// 草稿纸开着（不记在本机：每次进来都先看题）。
    private var scratchShown = false
    /// 换了一张草稿纸（换题 / 收起 / 展开）：窗格把笔架绑过去。
    var onScratchChange: () -> Void = {}
    /// 草稿纸那一块挪了 / 变大小了：窗格重摆笔架。
    var onScratchLayout: () -> Void = {}
    /// 眼前这道题的草稿纸会话（收起 / 列表页 / 没有题 = nil）。
    var scratchSession: DocSession? { scratch.isHidden ? nil : scratch.session }
    /// 草稿纸那一块在本视图里的位置（笔架摆在它上面）。
    var scratchFrame: NSRect? { scratchSession == nil ? nil : scratch.convert(scratch.bounds, to: self) }
    private let practice: ExercisePracticeView
    private let list: ExerciseListView
    private var bag = Set<AnyCancellable>()

    init(scope: ExerciseScope, workspace: WorkspaceManager, app: AppModel) {
        self.scope = scope
        self.workspace = workspace
        scratch = ExerciseScratchPane(app: app, workspace: workspace)
        deck = ExerciseDeck.shared(scope: scope, workspace: workspace, entering: true)
        practice = ExercisePracticeView(deck: deck, workspace: workspace)
        list = ExerciseListView(deck: deck, workspace: workspace)
        super.init(frame: .zero)
        header.material = .headerView
        header.blendingMode = .withinWindow
        progressLabel.font = .preferredFont(forTextStyle: .body)
        progressLabel.textColor = .labelColor
        progressLabel.lineBreakMode = .byTruncatingTail
        modeControl.target = self
        modeControl.action = #selector(modeChanged)
        unansweredButton.bezelStyle = .push
        unansweredButton.setButtonType(.pushOnPushOff)
        unansweredButton.title = L("Not Done Only")
        unansweredButton.toolTip = L("Show only the questions you haven’t done yet.")
        unansweredButton.target = self
        unansweredButton.action = #selector(unansweredToggled)
        unansweredButton.isHidden = !deck.offersUnansweredFilter
        redoAllButton.bezelStyle = .push
        redoAllButton.title = L("Redo All Questions")
        redoAllButton.image = NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: nil)
        redoAllButton.imagePosition = .imageLeading
        redoAllButton.contentTintColor = .labelColor
        redoAllButton.toolTip = L("Do every question in this list again. Your earlier answers stay in the practice history.")
        redoAllButton.target = self
        redoAllButton.action = #selector(redoAll)
        lastWrongButton.bezelStyle = .push
        lastWrongButton.setButtonType(.pushOnPushOff)
        lastWrongButton.title = L("Redo Last Wrong")
        lastWrongButton.target = self
        lastWrongButton.action = #selector(lastWrongToggled)
        tagPopup.controlSize = .regular
        tagPopup.target = self
        tagPopup.action = #selector(tagPicked)
        tagPopup.toolTip = L("Show only the questions with this tag.")
        tagPopup.isHidden = true
        separator.boxType = .separator
        scratchButton.bezelStyle = .push
        scratchButton.setButtonType(.pushOnPushOff)
        scratchButton.title = L("Scratch Paper")
        scratchButton.image = NSImage(systemSymbolName: "pencil.and.scribble", accessibilityDescription: nil)
        scratchButton.imagePosition = .imageLeading
        scratchButton.contentTintColor = .labelColor
        scratchButton.toolTip = L("Show this question’s scratch paper. Each question has its own; it stays with the question and you can keep writing on it after you answer.")
        scratchButton.target = self
        scratchButton.action = #selector(scratchToggled)
        scratchButton.state = .off
        scratch.isHidden = true
        scratch.onSessionChange = { [weak self] in self?.onScratchChange() }
        scratch.onClose = { [weak self] in self?.setScratchShown(false) }
        for v in [practice, list, scratch, header, scratchButton, progressLabel, redoAllButton, lastWrongButton, unansweredButton, tagPopup, modeControl,
                  separator] as [NSView] {
            addSubview(v)
        }

        practice.onOpenSource = { [weak self] e in self?.onOpenSource(e) }
        practice.onChange = { [weak self] in self?.syncHeader() }
        practice.agentWindow = { [weak self] in self?.agentWindow() }
        list.onOpenSource = { [weak self] e in self?.onOpenSource(e) }
        list.agentWindow = { [weak self] in self?.agentWindow() }
        list.onPractice = { [weak self] i in
            guard let self else { return }
            self.deck.index = i
            self.setMode(.practice)
            self.practice.show()
        }
        list.onRedo = { [weak self] ids, row in self?.redo(ids, from: row) }
        applyMode()
        list.reload()

        // 库里的习题变了（Agent 导入 / 补答案、收藏、移出错题本、删）→ 快照就地刷新
        // 连着变（Agent 一道一道导 / 改题，每次都要把这组题和作答统计整个重读）时 0.3 秒里只刷一次：
        // 第一下马上刷（自己点收藏这类要当场见效），这段时间里后面再来的并成最后一次。
        workspace.$exerciseRevision
            .dropFirst()
            .throttle(for: .milliseconds(300), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in
                guard let self else { return }
                self.deck.reload()
                self.practice.show()
                self.list.reload()
                self.syncHeader()
            }
            .store(in: &bag)

        // 平板开着同一组题（`EXERCISE-PLAN.md §10.4`）：平板那边答了 / 翻了 / 重做了 / 换了筛选，这边跟着重画。
        // Mac 本机的改动这边自己已经画过了，不重复。
        ExerciseDeck.changed
            .filter { [weak self] in $0.origin == .pad && $0.deck === self?.deck }
            .sink { [weak self] _ in
                guard let self else { return }
                self.practice.show()
                self.list.reload()
                self.syncHeader()
            }
            .store(in: &bag)

        // Agent / 链接把用户带到这一组的某一道（`ExerciseDeck.present`，`EXERCISE-PLAN.md §27`）：可能连练习 / 列表也换了。
        // 不抢键盘焦点——用户多半正在 Agent 输入框里打字。
        ExerciseDeck.changed
            .filter { [weak self] in $0.origin == .agent && $0.deck === self?.deck }
            .sink { [weak self] _ in
                guard let self else { return }
                if self.modeControl.selectedSegment != self.deck.mode.rawValue { self.applyMode(focus: false) }
                self.practice.show()
                self.list.reload()
                self.syncHeader()
            }
            .store(in: &bag)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override var isFlipped: Bool { true }

    private func syncHeader() {
        syncScratch()
        let n = deck.items.count
        let s = deck.sessionSummary
        var parts = [String(format: L("%d questions"), n)]
        if s.done > 0 { parts.append(String(format: L("this round: %d done, %d right"), s.done, s.correct)) }
        progressLabel.stringValue = parts.joined(separator: " · ")
        redoAllButton.isEnabled = deck.hasShownAnswers
        syncTagPopup()
        unansweredButton.state = deck.filter == .unanswered ? .on : .off   // 平板那边换了，这边跟着
        let wrongs = deck.lastWrongCount
        lastWrongButton.state = deck.filter == .lastWrong ? .on : .off
        lastWrongButton.isEnabled = deck.filter == .lastWrong || wrongs > 0   // 开着时总能关掉
        lastWrongButton.toolTip = L("Practice only the questions you got wrong last time, all ready to answer again. Get one right and it won’t come back next time.")
            + "\n" + String(format: L("Wrong last time here: %d"), wrongs)
    }

    /// 标签下拉：这一组里一个标签都没有、也没在按标签筛，就藏起来（免得多一个没用的控件）。
    private func syncTagPopup() {
        let tags = deck.availableTags
        let cur = deck.tagFilter
        tagPopup.isHidden = tags.isEmpty && cur == nil
        guard !tagPopup.isHidden else { return }
        var names = tags
        if let cur, !names.contains(where: { $0.caseInsensitiveCompare(cur) == .orderedSame }) { names.append(cur) }
        let key = ([cur ?? ""] + names).joined(separator: "\u{1}")
        if tagPopup.identifier?.rawValue != key {
            tagPopup.identifier = NSUserInterfaceItemIdentifier(key)
            tagPopup.removeAllItems()
            tagPopup.addItem(withTitle: L("All Tags"))
            tagPopup.menu?.addItem(.separator())
            for n in names { tagPopup.addItem(withTitle: n) }
        }
        if let cur, let i = names.firstIndex(where: { $0.caseInsensitiveCompare(cur) == .orderedSame }) {
            tagPopup.selectItem(at: i + 2)
        } else {
            tagPopup.selectItem(at: 0)
        }
        needsLayout = true
    }

    @objc private func tagPicked() {
        let i = tagPopup.indexOfSelectedItem
        deck.setTagFilter(i >= 2 ? tagPopup.titleOfSelectedItem : nil)
        practice.show()
        list.reload()
        syncHeader()
    }

    @objc private func redoAll() {
        // 开着「重做上次做错的」：再挑一遍上次做错的（这一轮答对的就不在了），而不是把答对的也拉回来重做
        if deck.filter == .lastWrong {
            deck.startLastWrongRound()
            restartPractice()
            return
        }
        redo(deck.items.map(\.id), from: 0)
    }

    @objc private func lastWrongToggled() {
        deck.setFilter(lastWrongButton.state == .on ? .lastWrong : .all)
        if deck.filter == .lastWrong { restartPractice(); return }   // 开 = 重做一轮：到练习页，从第一道练起
        practice.show()
        list.reload()
        syncHeader()
    }

    /// 重做一轮之后（`deck.index` 已挪到第一道）：切到练习页、从头计时重画。
    private func restartPractice() {
        setMode(.practice)
        practice.restart()
        list.reload()
        syncHeader()
    }

    /// 重做这几道题，切到练习页、从第 `row` 题开始。
    private func redo(_ ids: [String], from row: Int) {
        deck.redo(ids)
        deck.index = min(row, max(0, deck.items.count - 1))
        restartPractice()
    }

    @objc private func unansweredToggled() {
        deck.setFilter(unansweredButton.state == .on ? .unanswered : .all)
        practice.show()
        list.reload()
        syncHeader()
    }

    @objc private func modeChanged() {
        setMode(ExerciseDeck.Mode(rawValue: modeControl.selectedSegment) ?? .practice)
    }

    private func setMode(_ m: ExerciseDeck.Mode) {
        deck.mode = m
        applyMode()
    }

    private func applyMode(focus: Bool = true) {
        modeControl.selectedSegment = deck.mode.rawValue
        practice.isHidden = deck.mode != .practice
        scratchButton.isHidden = deck.mode != .practice
        if deck.mode != .practice { setScratchShown(false) }
        list.isHidden = deck.mode != .list
        if deck.mode == .list { list.reload() } else if focus { practice.takeFocus() }
        syncHeader()
    }

    override func layout() {
        super.layout()
        let b = bounds
        let headerH: CGFloat = 44
        header.frame = NSRect(x: 0, y: 0, width: b.width, height: topInset + headerH)
        let pad: CGFloat = 16
        modeControl.sizeToFit()
        let mw = modeControl.frame.width
        modeControl.frame = NSRect(x: b.width - pad - mw, y: topInset + (headerH - modeControl.frame.height) / 2,
                                   width: mw, height: modeControl.frame.height)
        // 往左依次排：只看没做过（错题本里不显示）、重做上次做错的、全部重做
        var right = modeControl.frame.minX
        tagPopup.sizeToFit()
        for b in [scratchButton, tagPopup, unansweredButton, lastWrongButton, redoAllButton] as [NSControl] where !b.isHidden {
            if b !== tagPopup { b.sizeToFit() }
            let bw = b.frame.width
            b.frame = NSRect(x: right - 10 - bw, y: topInset + (headerH - b.frame.height) / 2, width: bw, height: b.frame.height)
            right = b.frame.minX
        }
        let tw = max(0, right - pad * 2)
        let ph = progressLabel.intrinsicContentSize.height
        progressLabel.frame = NSRect(x: pad, y: topInset + (headerH - ph) / 2, width: tw, height: ph)
        separator.frame = NSRect(x: 0, y: header.frame.maxY, width: b.width, height: 1)
        let body = NSRect(x: 0, y: separator.frame.maxY, width: b.width, height: max(0, b.height - separator.frame.maxY))
        practice.frame = body
        list.frame = body
        if scratch.frame != body { scratch.frame = body; onScratchLayout() }
    }

    // MARK: - 草稿纸（`EXERCISE-PLAN.md §29`）

    @objc private func scratchToggled() { setScratchShown(scratchButton.state == .on) }

    /// 开 / 关这道题的草稿纸（盖在整块练习区上，顶上这一条留着）。关了键盘交回练习页。
    private func setScratchShown(_ on: Bool) {
        scratchButton.state = on ? .on : .off
        guard scratchShown != on else { return }
        scratchShown = on
        scratch.isHidden = !on
        syncScratch()
        onScratchChange()
        if !on { practice.takeFocus() }
    }

    /// 草稿纸跟着眼前这道题换（收起 / 列表页 / 不在窗口里 = 放掉，平板若开着同一道题会话留给它）。
    private func syncScratch() {
        guard window != nil, deck.mode == .practice, !scratch.isHidden, let e = deck.current else {
            if scratch.host != nil { scratch.detach() }
            return
        }
        let no = e.number.isEmpty ? String(deck.index + 1) : e.number
        scratch.show(e, title: String(format: L("Scratch Paper · Question %@"), no))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncScratch()
    }


}
