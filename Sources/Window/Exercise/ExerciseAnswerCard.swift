import AppKit
import MarkdownEngineNative
import UniCore

/// 主观题的**浮动作答框**（`EXERCISE-PLAN.md §36`，用户 2026-12-11：「应用题的答案输入框做成悬浮的，方便边看题边做」「然后可以收纳起来」）。
///
/// 本视图是铺满练习区（不含底部翻页那条）的透明浮层，自己不吃鼠标，里面两样东西二选一：
/// - **展开**：`FloatingCardView`（系统玻璃，决策 9）——标题条拖动挪位置，左 / 上边与左上角拖动改尺寸，右下角贴着浮层；
///   里面是 Markdown 引擎的编辑区（所见即所得，配法同题目笔记）+ 底部「提交」。位置和尺寸松手时记在本机。
/// - **收起**：右下角一枚圆形玻璃按钮，点一下展开；有没交的字时按钮右上角带个小圆点，免得忘了交。收没收记在本机。
///
/// 只在「主观题、还没交」时露出来（练习页 `ExercisePracticeView.syncAnswerCard` 管）；交卷后「你的作答」和参考答案
/// 回到题目下面（`ExerciseFreeAnswerView`）。草稿照旧经练习页写进 `ExerciseDeck.drafts`。
/// 浮层放在练习页与草稿纸**之上**（`ExerciseTabView` 加的），开着草稿纸也能边演算边写。
@MainActor
final class ExerciseAnswerCard: NSView {
    /// 输入变了（练习页存草稿、刷「提交」能不能点）。
    var onEdit: () -> Void = {}
    /// 点「提交」/ 编辑区里按 ⌘Return。
    var onSubmit: () -> Void = {}
    /// 编辑区里按了 Esc（练习页把键盘焦点拿回去：← → / Return 下一题）。
    var onEndEditing: () -> Void = {}

    static let fontSize: CGFloat = 15
    static let defaultSize = CGSize(width: 460, height: 280)
    static let minSize = CGSize(width: 300, height: 180)
    static let pillSize: CGFloat = 40

    /// 本机记住的东西（位置 / 尺寸 / 收没收）。
    enum K {
        static let w = "exercise.answerCard.w"
        static let h = "exercise.answerCard.h"
        static let dx = "exercise.answerCard.dx"
        static let dy = "exercise.answerCard.dy"
        static let collapsed = "exercise.answerCard.collapsed"
    }

    /// 编辑区（离屏测试直接驱动它）。
    let editor: MarkdownEditorView
    private let textScroll: NSScrollView
    let card: FloatingCardView
    let submitButton = NSButton()
    private let titleLabel = FloatingCardView.titleLabel(truncating: .byTruncatingTail)
    /// 收起后的圆形按钮与它的「有没交的字」圆点。显隐切在外面这层普通容器上：直接藏玻璃视图，离屏出图时照样画出来。
    let pill = FlippedView()
    private let pillGlass = GlassShell(capsule: true)
    let pillButton = NSButton()
    let draftDot = NSImageView()
    private(set) var collapsed: Bool
    /// 交过了（练习页锁上；再做一次 / 换题时 `begin` 解开）。
    private(set) var isLocked = false

    /// 现在写着的。
    var text: String { editor.text }

    override var isFlipped: Bool { true }

    init() {
        (editor, textScroll) = MarkdownNoteEditor.makeCompact(fontSize: Self.fontSize,
                                                              placeholder: L("Write your answer here. Use $…$ for formulas."))
        let d = UserDefaults.standard
        let w = d.double(forKey: K.w), h = d.double(forKey: K.h)
        let size = (w >= Self.minSize.width && h >= Self.minSize.height) ? CGSize(width: w, height: h) : Self.defaultSize
        card = FloatingCardView(geometry: FloatingCardGeometry(size: size, offset: CGSize(width: d.double(forKey: K.dx), height: d.double(forKey: K.dy)),
                                                               minSize: Self.minSize))
        collapsed = d.bool(forKey: K.collapsed)
        super.init(frame: .zero)
        setUpEditor()
        buildCard()
        buildPill()
        addSubview(card)
        addSubview(pill)
        syncCollapsed()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    private func setUpEditor() {
        editor.onTextChange = { [weak self] _ in self?.edited() }
        // ⌘ 点链接：网址交给系统；`[[…]]` 这里没有工作区可跳，不动（同题目笔记）
        editor.onLinkClick = { link in
            if link.kind == .url, let url = URL(string: link.target), url.scheme != nil { NSWorkspace.shared.open(url) }
            return true
        }
        editor.keyInterceptor = { [weak self] event in self?.intercept(event) ?? false }
    }

    private func buildCard() {
        card.headerHeight = 30
        card.footerHeight = 44
        card.onCommit = { g in
            let d = UserDefaults.standard
            d.set(Double(g.size.width), forKey: K.w)
            d.set(Double(g.size.height), forKey: K.h)
            d.set(Double(g.offset.width), forKey: K.dx)
            d.set(Double(g.offset.height), forKey: K.dy)
        }
        let icon = NSImageView(image: NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 11, weight: .regular)
        icon.contentTintColor = .labelColor
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let fold = CardIconButton("chevron.down", L("Collapse")) { [weak self] in self?.setCollapsed(true) }
        let stack = NSStackView(views: [icon, titleLabel, spacer, fold])
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 8)
        pinEdges(stack, in: card.header)
        textScroll.translatesAutoresizingMaskIntoConstraints = false
        card.body.addSubview(textScroll)
        NSLayoutConstraint.activate([
            textScroll.leadingAnchor.constraint(equalTo: card.body.leadingAnchor, constant: 10),
            textScroll.trailingAnchor.constraint(equalTo: card.body.trailingAnchor, constant: -10),
            textScroll.topAnchor.constraint(equalTo: card.body.topAnchor, constant: 10),
            textScroll.bottomAnchor.constraint(equalTo: card.body.bottomAnchor, constant: -10),
        ])
        submitButton.bezelStyle = .push
        submitButton.title = L("Submit")
        submitButton.contentTintColor = .labelColor
        submitButton.keyEquivalent = "\r"
        submitButton.keyEquivalentModifierMask = .command
        submitButton.toolTip = L("Submit (⌘Return)")
        submitButton.target = self
        submitButton.action = #selector(submitTapped)
        submitButton.isEnabled = false
        submitButton.translatesAutoresizingMaskIntoConstraints = false
        card.footer.addSubview(submitButton)
        NSLayoutConstraint.activate([
            submitButton.trailingAnchor.constraint(equalTo: card.footer.trailingAnchor, constant: -10),
            submitButton.centerYAnchor.constraint(equalTo: card.footer.centerYAnchor),
            submitButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 88),
        ])
    }

    private func buildPill() {
        pillButton.isBordered = false
        pillButton.image = NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: L("Show Answer Box"))?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .regular))
        pillButton.imagePosition = .imageOnly
        pillButton.contentTintColor = .labelColor
        pillButton.toolTip = L("Show Answer Box")
        pillButton.target = self
        pillButton.action = #selector(expandTapped)
        draftDot.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: L("Unsubmitted answer"))
        draftDot.symbolConfiguration = .init(pointSize: 7, weight: .regular)
        draftDot.contentTintColor = .controlAccentColor
        pill.addSubview(pillGlass)
        for v in [pillButton, draftDot] as [NSView] { pillGlass.content.addSubview(v) }
    }

    private func pinEdges(_ v: NSView, in host: NSView) {
        v.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: host.leadingAnchor), v.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            v.topAnchor.constraint(equalTo: host.topAnchor), v.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
    }

    // MARK: - 换题 / 交卷

    /// 等着作答：换上这道题的标题和草稿（`setText` 不算编辑、不回报 `onEdit`；字一样就不动，免得光标跳回开头）。
    func begin(title: String, draft: String) {
        isLocked = false
        titleLabel.stringValue = title
        if editor.text != draft { editor.setText(draft) }
        syncDraftDot()
    }

    /// 交过了：焦点还在编辑区上就先放掉（练习页随后把浮层藏起来）。
    func lock() {
        isLocked = true
        if window?.firstResponder === editor { window?.makeFirstResponder(nil) }
    }

    func setSubmitEnabled(_ on: Bool) { submitButton.isEnabled = on }

    // MARK: - 收起 / 展开

    func setCollapsed(_ on: Bool) {
        guard on != collapsed else { return }
        if on, window?.firstResponder === editor { onEndEditing() }   // 收起时焦点别留在看不见的编辑区里
        collapsed = on
        UserDefaults.standard.set(on, forKey: K.collapsed)
        syncCollapsed()
        if !on { window?.makeFirstResponder(editor) }   // 展开 = 要写了
    }

    private func syncCollapsed() {
        card.isHidden = collapsed
        pill.isHidden = !collapsed
        syncDraftDot()
        needsLayout = true
    }

    private func syncDraftDot() {
        draftDot.isHidden = !collapsed || editor.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @objc private func expandTapped() { setCollapsed(false) }
    @objc private func submitTapped() { onSubmit() }

    private func edited() {
        syncDraftDot()
        onEdit()
    }

    // MARK: - 按键

    /// 编辑区的按键：⌘Return 提交；Esc 把焦点还给练习页。输入法正在组字时都不拦（那一下归输入法）。
    func intercept(_ event: NSEvent) -> Bool {
        guard !editor.hasMarkedText() else { return false }
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        switch (event.keyCode, mods) {
        case (36, .command), (76, .command):   // ⌘Return / ⌘Enter
            onSubmit()
            return true
        case (53, []):                          // Esc
            onEndEditing()
            return true
        default:
            return false
        }
    }

    // MARK: - 排版

    override func layout() {
        super.layout()
        card.place(in: bounds.size)
        let m = FloatingCardGeometry.margin, s = Self.pillSize
        pill.frame = NSRect(x: bounds.width - m - s, y: bounds.height - m - s, width: s, height: s)
        pillGlass.frame = pill.bounds
        pillButton.frame = NSRect(x: 0, y: 0, width: s, height: s)
        draftDot.frame = NSRect(x: s - 13, y: 4, width: 9, height: 9)
    }

    /// 空白处透到下面的练习页 / 草稿纸，只有卡片和圆钮吃鼠标。
    override func hitTest(_ point: NSPoint) -> NSView? {
        let v = super.hitTest(point)
        return v === self ? nil : v
    }
}
