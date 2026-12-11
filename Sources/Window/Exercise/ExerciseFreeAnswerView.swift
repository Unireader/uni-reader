import AppKit
import UniCore

/// 填空 / 主观题的作答区（`EXERCISE-PLAN.md §11.2`）：练习页里选项那一块换成它。
/// - 填空：每空一个输入框；交卷后锁住，对得上参考答案的空标绿勾（最终判错时对不上的标红叉）。
/// - 主观题：作答时这里什么都不显示——编辑区浮在练习页上（`ExerciseAnswerCard`，`EXERCISE-PLAN.md §36`）；
///   交卷后这里显示渲染好的「你的作答」。
/// - 填空没交的输入每改一次报 `onEdit`，练习页写进 `ExerciseDeck.drafts`（本机存盘，退出重开还在，`EXERCISE-PLAN.md §35`）。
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
    /// 在最后一空按回车 = 提交。
    var onSubmit: () -> Void = {}

    private var kind: ExerciseKind = .subjective
    private var locked = false
    /// 显示的是交过的作答（只读）。
    var isLocked: Bool { locked }

    private var blankLabels: [NSTextField] = []
    private var blankFields: [NSTextField] = []
    private var blankMarks: [NSImageView] = []

    private let mineTitle = NSTextField(labelWithString: L("Your Answer"))
    private let mineView = StaticMarkdownView(text: "", fontSize: 15)
    private let refTitle = NSTextField(labelWithString: L("Reference Answer"))
    private let refView = StaticMarkdownView(text: "", fontSize: 15)
    private var mineText = ""
    private var refText: String?

    init() {
        super.init(frame: .zero)
        for t in [mineTitle, refTitle] {
            t.font = .preferredFont(forTextStyle: .headline)
            t.textColor = .labelColor
        }
        for v in [mineView, refView] { v.onHeightChange = { [weak self] in self?.heightMayChange() } }
        for v in [mineTitle, mineView, refTitle, refView] as [NSView] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override var isFlipped: Bool { true }

    // MARK: - 换题 / 显示

    /// 等着作答：填空是空输入框（有草稿就填回去）；主观题什么都不显示（编辑区在浮动作答框里）。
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
        let mine = e.kind == .subjective ? a.response.text.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        if mine != mineText { mineText = mine; mineView.update(text: mine) }
        let ref = Self.referenceMarkdown(e)
        if ref != refText { refText = ref; refView.update(text: ref ?? "") }
        refreshControls()
        heightMayChange()
    }

    /// 填空现在写的（交卷 / 存草稿用）；别的题型是空的（主观题的字在浮动作答框里）。
    var response: ExerciseResponse {
        var r = ExerciseResponse()
        if kind == .fill { r.blanks = blankFields.map { $0.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) } }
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
        // 主观题交卷后的「你的作答」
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
