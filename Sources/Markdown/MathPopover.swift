import AppKit
import MarkdownEngineNative
import UniCore

/// 编辑时长公式不展开源码、照样显示成公式，点它（或选中时按回车）弹出来改（引擎 v0.45.0 `collapseLongMath` / `onMathClick`；
/// 2026-12-14 用户要：「长公式的弹窗编辑，类似之前的 link 那样……弹窗里面预览，这样 md 主体不会因为长公式很难用」）。
/// 标题 + 源码框（等宽、折行，⌥回车换行）+ 实时预览 + 出错提示 +「取消」「确定」。写回走引擎的 `replaceMath`（一步撤销，
/// 引用块 / 列表里的多行块公式由引擎补回每行前缀）。样子同 `LinkURLPopover`。
@MainActor
final class MathPopover: NSViewController, NSPopoverDelegate, NSTextFieldDelegate {
    /// 设置 › Markdown 的开关（默认开）。
    static let collapseKey = "markdownCollapseLongMath"
    static var collapse: Bool { UserDefaults.standard.object(forKey: collapseKey) as? Bool ?? true }
    /// 多长算长公式（TeX 字符数，不算 `$`；引擎默认 40）。
    static let longLength = 40

    let field = NSTextField()
    let preview: MarkdownStaticView
    let errorLabel = NSTextField(wrappingLabelWithString: "")
    private weak var editor: MarkdownEditorView?
    private let click: MDMathClick
    /// 弹框打开时整个公式在正文里的原文：确定时还一样才写（弹框开着时别处同步改了正文，范围就不是这个公式了）。
    private let original: String
    private let popover = NSPopover()
    private static var current: MathPopover?

    static func show(_ click: MDMathClick, in editor: MarkdownEditorView) {
        current?.popover.performClose(nil)
        let p = MathPopover(click: click, editor: editor)
        current = p
        p.popover.contentViewController = p
        p.popover.behavior = .transient
        p.popover.delegate = p
        p.popover.show(relativeTo: click.rect, of: editor, preferredEdge: .maxY)
        p.view.window?.makeFirstResponder(p.field)
    }

    init(click: MDMathClick, editor: MarkdownEditorView) {
        self.click = click
        self.editor = editor
        let text = editor.text as NSString
        original = NSMaxRange(click.range) <= text.length ? text.substring(with: click.range) : ""
        let dark = editor.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        preview = MarkdownStaticView(dark: dark, baseSize: 15)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 宽度：源码框与预览同宽，够放下一行常见的长公式。
    static let width: CGFloat = 440

    override func loadView() {
        let title = NSTextField(labelWithString: L(click.isBlock ? "Display Formula" : "Formula"))
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        title.textColor = .labelColor

        field.stringValue = click.tex
        field.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        field.usesSingleLineMode = false
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.lineBreakMode = .byCharWrapping
        field.maximumNumberOfLines = 6
        field.preferredMaxLayoutWidth = Self.width
        field.toolTip = L("Option-Return starts a new line")
        field.target = self
        field.action = #selector(commit)
        field.delegate = self

        errorLabel.textColor = .systemRed
        errorLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        errorLabel.preferredMaxLayoutWidth = Self.width

        let cancel = NSButton(title: L("Cancel"), target: self, action: #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"
        let ok = NSButton(title: L("OK"), target: self, action: #selector(commit))
        ok.keyEquivalent = "\r"
        let buttons = NSStackView(views: [cancel, ok])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        // 预览 + 出错提示：竖排，提示藏起来时连同它上面的间距一起收掉（不留一截空白）
        let previewStack = NSStackView(views: [preview, errorLabel])
        previewStack.orientation = .vertical
        previewStack.alignment = .leading
        previewStack.spacing = 6
        previewStack.detachesHiddenViews = true
        let box = NSView()
        for v in [title, field, previewStack, buttons] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(v)
        }
        let m: CGFloat = 16
        fieldHeight = field.heightAnchor.constraint(equalToConstant: fieldHeightFor(click.tex))
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: box.topAnchor, constant: 14),
            title.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: m),
            field.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 8),
            field.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: m),
            field.widthAnchor.constraint(equalToConstant: Self.width),
            field.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -m),
            fieldHeight!,
            previewStack.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 12),
            previewStack.leadingAnchor.constraint(equalTo: field.leadingAnchor),
            previewStack.trailingAnchor.constraint(equalTo: field.trailingAnchor),
            preview.widthAnchor.constraint(equalToConstant: Self.width),
            errorLabel.widthAnchor.constraint(equalToConstant: Self.width),
            buttons.topAnchor.constraint(equalTo: previewStack.bottomAnchor, constant: 12),
            buttons.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -m),
            buttons.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -14),
        ])
        preview.onHeightChange = { [weak self] _ in self?.fitSize() }
        view = box
        refreshPreview()
    }

    private var fieldHeight: NSLayoutConstraint?

    /// 源码框按内容折几行就多高（1～6 行，再多就在框里滚）。
    private func fieldHeightFor(_ text: String) -> CGFloat {
        func height(_ str: String) -> CGFloat {
            guard let cell = field.cell?.copy() as? NSTextFieldCell else { return 22 }
            cell.stringValue = str
            return cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: Self.width, height: 10_000)).height
        }
        let one = height(" ")
        let line = field.font.map { NSLayoutManager().defaultLineHeight(for: $0) } ?? 14
        return min(height(text.isEmpty ? " " : text), one + line * 5)
    }

    /// 预览换成框里的公式，出错就在预览下面说哪里错（引擎 `mathError`；预览本身把出错的源码画成红字）。
    func refreshPreview() {
        let tex = field.stringValue
        preview.markdown = click.isBlock ? "$$\n" + tex + "\n$$" : "$" + tex + "$"
        let err = tex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? nil : MDEngine.mathError(tex, display: click.isBlock)
        errorLabel.stringValue = err ?? ""
        errorLabel.isHidden = err == nil
        fitSize()
    }

    private func fitSize() {
        guard isViewLoaded else { return }
        view.layoutSubtreeIfNeeded()
        preferredContentSize = view.fittingSize
    }

    func controlTextDidChange(_ obj: Notification) {
        let h = fieldHeightFor(field.stringValue)
        if let c = fieldHeight, c.constant != h { c.constant = h }
        refreshPreview()
    }

    /// ⌥回车 / ⌃回车：源码里换行（块公式写多行用）；回车是确定。
    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        guard sel == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) else { return false }
        textView.insertText("\n", replacementRange: textView.selectedRange())
        return true
    }

    @objc private func cancel() { popover.performClose(nil) }

    @objc func commit() {
        if let editor { Self.apply(field.stringValue, click: click, original: original, in: editor) }
        popover.performClose(nil)
    }

    func popoverDidClose(_ notification: Notification) {
        if Self.current === self { Self.current = nil }
    }

    /// 把新公式写回去。没变 / 空的不写；弹框开着时这个公式在正文里被改掉了也不写（响一声）。返回写了没有。
    @discardableResult
    static func apply(_ input: String, click: MDMathClick, original: String, in editor: MarkdownEditorView) -> Bool {
        let tex = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tex.isEmpty, tex != click.tex.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        let text = editor.text as NSString
        guard NSMaxRange(click.range) <= text.length, text.substring(with: click.range) == original else {
            NSSound.beep()
            return false
        }
        return editor.replaceMath(click, tex: tex)
    }
}
