import AppKit
import MarkdownEngineNative
import UniCore

/// 填空 / 主观题的作答区（`EXERCISE-PLAN.md §11.2`）：练习页里选项那一块换成它。
/// - 填空：每空一个输入框；交卷后锁住，对得上参考答案的空标绿勾（最终判错时对不上的标红叉）。
/// - 主观题：Markdown 引擎的编辑区，**所见即所得**（同题目笔记 `ExerciseNoteView`，用户 2026-12-09 要的）：公式 `$…$`、列表、加粗
///   边写边按排版显示；⌘Return 提交、Esc 把键盘焦点还给练习页；交卷后换成渲染好的「你的作答」。
/// - 没交的输入每改一次报 `onEdit`，练习页写进 `ExerciseDeck.drafts`（本机存盘，退出重开还在，`EXERCISE-PLAN.md §35`）。
/// 手写演算不在这里：每道题有自己的草稿纸，在练习页下半部分（`ExerciseScratchPane`，`EXERCISE-PLAN.md §29`；
/// 原来的手写小画板 2026-11-14 按用户要求拿掉了）。选择题用到它时什么都不显示（高度 0）。
/// 交卷后下面亮出参考答案。对错、评语、自己判的按钮在练习页上，和选择题共用结果那一行。
/// 排版同练习页：按 frame 手摆，`height(forWidth:)` 与 `layout()` 走同一个 `arrange`。
@MainActor
final class ExerciseFreeAnswerView: NSView, NSTextFieldDelegate {
    /// 高度变了（练习页整列重摆）。
    var onHeightChange: () -> Void = {}
    /// 输入变了（练习页存草稿、刷「提交」能不能点）。
    var onEdit: () -> Void = {}
    /// 在最后一空按回车 / 主观题里按 ⌘Return = 提交。
    var onSubmit: () -> Void = {}
    /// 主观题编辑区里按了 Esc（练习页把键盘焦点拿回去：← → / Return 下一题）。
    var onEndEditing: () -> Void = {}

    static let fontSize: CGFloat = 15
    static let minEditorHeight: CGFloat = 96
    static let maxEditorHeight: CGFloat = 320

    private var kind: ExerciseKind = .subjective
    private var locked = false
    /// 显示的是交过的作答（只读）。
    var isLocked: Bool { locked }

    private var blankLabels: [NSTextField] = []
    private var blankFields: [NSTextField] = []
    private var blankMarks: [NSImageView] = []

    /// 主观题的编辑区（离屏测试直接驱动它）。
    let editor: MarkdownEditorView
    private let textScroll: NSScrollView
    /// 编辑区上次排出来的高度（已夹在 96~320 里），变了才通知练习页重摆。
    private var textHeight: CGFloat = 96

    private let mineTitle = NSTextField(labelWithString: L("Your Answer"))
    private let mineView = StaticMarkdownView(text: "", fontSize: 15)
    private let refTitle = NSTextField(labelWithString: L("Reference Answer"))
    private let refView = StaticMarkdownView(text: "", fontSize: 15)
    private var mineText = ""
    private var refText: String?

    init() {
        // 编辑区的配法同题目笔记（`ExerciseNoteView`）：小框留 8pt 边、标题 / 列表用批注的小尺度、底色跟系统文本框
        MarkdownLook.installStrings()
        let size = Self.fontSize
        let engine = MDEngine(dark: NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua,
                              baseSize: Float(size))
        engine.setPage(top: 8, left: 8, bottom: 8, right: 8, maxWidth: 0)
        MarkdownLook.applyCompact(engine)
        MarkdownLook.applySystem(engine, appearance: NSApp.effectiveAppearance, fontSize: size, background: .textBackgroundColor)
        editor = MarkdownEditorView(engine: engine)
        MarkdownLook.track(editor)   // 中英文自动间距跟设置走
        editor.placeholder = L("Write your answer here. Use $…$ for formulas.")
        editor.customBlocks = NoteCustomBlocks.make(engine: engine, live: true, host: editor)
        editor.onAppearanceChange = { view in
            MarkdownLook.applySystem(view.engine, appearance: view.effectiveAppearance, fontSize: size,
                                     background: .textBackgroundColor)
            view.refresh()
        }
        textScroll = editor.makeScrollView()
        // 系统文本框的样子：凹边框（标准控件属性，不自己画）
        textScroll.borderType = .bezelBorder
        super.init(frame: .zero)
        editor.onTextChange = { [weak self] _ in self?.onEdit() }
        editor.onLayout = { [weak self] in self?.editorDidLayout() }
        // ⌘ 点链接：网址交给系统；`[[…]]` 这里没有工作区可跳，不动（同题目笔记）
        editor.onLinkClick = { link in
            if link.kind == .url, let url = URL(string: link.target), url.scheme != nil { NSWorkspace.shared.open(url) }
            return true
        }
        editor.keyInterceptor = { [weak self] event in self?.intercept(event) ?? false }

        for t in [mineTitle, refTitle] {
            t.font = .preferredFont(forTextStyle: .headline)
            t.textColor = .labelColor
        }
        for v in [mineView, refView] { v.onHeightChange = { [weak self] in self?.heightMayChange() } }
        for v in [textScroll, mineTitle, mineView, refTitle, refView] as [NSView] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override var isFlipped: Bool { true }

    // MARK: - 换题 / 显示

    /// 等着作答：空输入框（有草稿就填回去）。
    func begin(_ e: Exercise, draft: ExerciseResponse?) {
        kind = e.kind
        locked = false
        makeBlanks(e.kind == .fill ? e.blankCount : 0)
        for (i, f) in blankFields.enumerated() {
            f.stringValue = draft.map { $0.blanks.indices.contains(i) ? $0.blanks[i] : "" } ?? ""
            f.isEditable = true
            f.isSelectable = true
            blankMarks[i].image = nil
        }
        // 换上这道题的草稿（`setText` 不算编辑、不回报 `onEdit`，撤销记录从头开始）；字一样就不动，免得光标跳回开头
        let text = draft?.text ?? ""
        if editor.text != text { editor.setText(text) }
        mineText = ""
        refText = nil
        mineView.update(text: "")
        refView.update(text: "")
        refreshControls()
        heightMayChange()
    }

    /// 交过了：锁住、显示作答和参考答案。
    func showAnswered(_ e: Exercise, answer a: ExerciseDeck.Answer) {
        kind = e.kind
        locked = true
        makeBlanks(e.kind == .fill ? e.blankCount : 0)
        let matches = e.blankMatches(a.response.blanks)
        for (i, f) in blankFields.enumerated() {
            f.stringValue = a.response.blanks.indices.contains(i) ? a.response.blanks[i] : ""
            f.isEditable = false
            f.isSelectable = true
            if matches.indices.contains(i), matches[i] {
                blankMarks[i].image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: L("Correct"))
                blankMarks[i].contentTintColor = .systemGreen
            } else if a.correct == false, e.hasAnswer {
                blankMarks[i].image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: L("Wrong"))
                blankMarks[i].contentTintColor = .systemRed
            } else {
                blankMarks[i].image = nil
            }
        }
        // 交卷后编辑区收起（只显示渲染好的「你的作答」）：焦点还在它身上就先放掉
        if window?.firstResponder === editor { window?.makeFirstResponder(nil) }
        let mine = e.kind == .subjective ? a.response.text.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        if mine != mineText { mineText = mine; mineView.update(text: mine) }
        let ref = Self.referenceMarkdown(e)
        if ref != refText { refText = ref; refView.update(text: ref ?? "") }
        refreshControls()
        heightMayChange()
    }

    /// 现在输入框里写的（交卷 / 存草稿用）。
    var response: ExerciseResponse {
        var r = ExerciseResponse()
        switch kind {
        case .fill: r.blanks = blankFields.map { $0.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
        case .subjective: r.text = editor.text
        default: break
        }
        return r
    }

    /// 参考答案那一块的 Markdown：填空每空一行（另外认可的写法跟在后面）；主观题就是参考答案正文。没有 → nil。
    static func referenceMarkdown(_ e: Exercise) -> String? {
        switch e.kind {
        case .fill:
            guard e.hasAnswer else { return nil }
            return (0..<e.blankCount).map { i in
                let forms = e.acceptedForms(blank: i)
                var s = forms.first ?? ""
                if forms.count > 1 {
                    s = String(format: L("%@ (also accepted: %@)"), s, forms.dropFirst().joined(separator: " / "))
                }
                return "- " + String(format: L("Blank %d: %@"), i + 1, s)
            }.joined(separator: "\n")
        case .subjective: return e.referenceText
        default: return nil
        }
    }

    private func makeBlanks(_ n: Int) {
        guard blankFields.count != n else { return }
        for v in blankLabels + blankFields + blankMarks as [NSView] { v.removeFromSuperview() }
        blankLabels = (0..<n).map { i in
            let l = NSTextField(labelWithString: String(format: L("Blank %d"), i + 1))
            l.font = .systemFont(ofSize: 14, weight: .semibold)
            l.textColor = .labelColor
            return l
        }
        blankFields = (0..<n).map { _ in
            let f = NSTextField(string: "")
            f.font = .systemFont(ofSize: 15)
            f.bezelStyle = .roundedBezel
            f.delegate = self
            f.lineBreakMode = .byTruncatingTail
            return f
        }
        blankMarks = (0..<n).map { _ in
            let m = NSImageView()
            m.symbolConfiguration = .init(pointSize: 16, weight: .regular)
            return m
        }
        for (i, f) in blankFields.enumerated() where i + 1 < n { f.nextKeyView = blankFields[i + 1] }
        for v in blankLabels + blankFields + blankMarks as [NSView] { addSubview(v) }
    }

    private func refreshControls() {
        let fill = kind == .fill
        textScroll.isHidden = fill || kind.isChoice || locked
        mineTitle.isHidden = !locked || mineText.isEmpty
        mineView.isHidden = mineTitle.isHidden
        refTitle.isHidden = !locked || refText == nil
        refView.isHidden = refTitle.isHidden
    }

    private func heightMayChange() {
        needsLayout = true
        onHeightChange()
    }

    // MARK: - 操作

    func controlTextDidChange(_ obj: Notification) { onEdit() }

    /// 填空框里按回车：跳到下一空；最后一空 = 提交。
    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        guard sel == #selector(NSResponder.insertNewline(_:)), let f = control as? NSTextField,
              let i = blankFields.firstIndex(of: f) else { return false }
        if i + 1 < blankFields.count { window?.makeFirstResponder(blankFields[i + 1]) } else { onSubmit() }
        return true
    }

    /// 主观题编辑区的按键：⌘Return 提交；Esc 把焦点还给练习页。输入法正在组字时都不拦（那一下归输入法）。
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

    /// 编辑区排完一次（打字、换题、公式图到了）：高度变了就让练习页重摆。
    private func editorDidLayout() {
        let h = Self.clampEditor(editor.engine.docHeight)
        if abs(h - textHeight) > 0.5 { heightMayChange() }
    }

    /// 编辑区随内容长高：约四行起步，最多 320，超出框内滚。
    private static func clampEditor(_ docHeight: CGFloat) -> CGFloat {
        min(maxEditorHeight, max(minEditorHeight, ceil(docHeight) + 2))   // + 凹边框上下各 1
    }

    /// 按宽度 `w` 量编辑区要多高：引擎按编辑区里实际的宽（去掉凹边框左右各 1）排一次。
    private func measureEditor(width w: CGFloat) -> CGFloat {
        editor.engine.layout(width: max(40, w - 2))
        return Self.clampEditor(editor.engine.docHeight)
    }

    // MARK: - 排版

    func height(forWidth w: CGFloat) -> CGFloat { arrange(width: w, apply: false) }

    override func layout() {
        super.layout()
        _ = arrange(width: bounds.width, apply: true)
    }

    private func arrange(width w: CGFloat, apply: Bool) -> CGFloat {
        func put(_ v: NSView, _ r: NSRect) { if apply { v.frame = r } }
        var y: CGFloat = 0
        // 填空：一空一行
        let labelW: CGFloat = 64, markW: CGFloat = 26
        for i in blankFields.indices {
            put(blankLabels[i], NSRect(x: 0, y: y + 4, width: labelW, height: 18))
            put(blankFields[i], NSRect(x: labelW + 4, y: y, width: max(60, w - labelW - 4 - markW), height: 26))
            put(blankMarks[i], NSRect(x: w - 20, y: y + 3, width: 20, height: 20))
            y += 34
        }
        if !blankFields.isEmpty { y += 4 }
        // 主观题：输入框 / 交卷后的「你的作答」
        if !textScroll.isHidden {
            let h = measureEditor(width: w)
            if apply { textHeight = h }
            put(textScroll, NSRect(x: 0, y: y, width: w, height: h))
            y += h + 10
        }
        if !mineView.isHidden {
            put(mineTitle, NSRect(x: 0, y: y, width: w, height: 20))
            y += 26
            let h = mineView.intrinsicContentSize.height
            put(mineView, NSRect(x: 0, y: y, width: w, height: h))
            y += h + 12
        }
        if !refView.isHidden {
            put(refTitle, NSRect(x: 0, y: y, width: w, height: 20))
            y += 26
            let h = refView.intrinsicContentSize.height
            put(refView, NSRect(x: 0, y: y, width: w, height: h))
            y += h + 6
        }
        return y
    }
}
