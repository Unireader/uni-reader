import AppKit
import MarkdownEngineNative
import UniCore

/// 编辑时收成图标的链接地址，点图标弹出来改（引擎 v0.41.0 `collapseLinkURLs` / `onLinkURLClick`；2026-12-12 用户要：
/// 「进入编辑后显示文字正常显示，link 显示为一个链接图标，点击后弹出一个弹窗输入；可以在设置里关闭」）。
/// 标题 + 地址框 +「取消」「确定」：回车确定，Esc / 点别处取消。写回走引擎的 `replace`（一步撤销、照常自动存盘）。
@MainActor
final class LinkURLPopover: NSViewController, NSPopoverDelegate, NSTextFieldDelegate {
    /// 设置 › Markdown 的开关（默认开）。
    static let collapseKey = "markdownCollapseLinkURLs"
    static var collapse: Bool { UserDefaults.standard.object(forKey: collapseKey) as? Bool ?? true }

    private let field = NSTextField()
    private weak var editor: MarkdownEditorView?
    /// 原地址与它在正文里的范围（引擎给的 `MDLinkURLClick.url` / `urlRange`）。
    private let url: String
    private let urlRange: NSRange
    private let popover = NSPopover()
    /// 开着的那一个（popover 不持有内容控制器以外的东西，关掉前要有人留着它）。
    private static var current: LinkURLPopover?

    static func show(_ click: MDLinkURLClick, in editor: MarkdownEditorView) {
        current?.popover.performClose(nil)
        let p = LinkURLPopover(url: click.url, range: click.urlRange, editor: editor)
        current = p
        p.popover.contentViewController = p
        p.popover.behavior = .transient
        p.popover.delegate = p
        p.popover.show(relativeTo: click.rect, of: editor, preferredEdge: .maxY)
        p.view.window?.makeFirstResponder(p.field)
    }

    init(url: String, range: NSRange, editor: MarkdownEditorView) {
        self.url = url
        self.urlRange = range
        self.editor = editor
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 标题、能折行看全的地址框（长链接一行放不下）、右下角「取消」「确定」——系统控件，样子交给系统
    /// （2026-12-13 用户嫌原来「一行输入框 + 大按钮」挤在一起难看）。
    override func loadView() {
        let title = NSTextField(labelWithString: L("Link address"))
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        title.textColor = .labelColor

        field.stringValue = url
        field.placeholderString = L("Link address")
        field.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        field.usesSingleLineMode = false
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.lineBreakMode = .byCharWrapping
        field.maximumNumberOfLines = 4
        field.preferredMaxLayoutWidth = Self.width
        field.target = self
        field.action = #selector(commit)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: Self.width).isActive = true

        let cancel = NSButton(title: L("Cancel"), target: self, action: #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"
        let ok = NSButton(title: L("OK"), target: self, action: #selector(commit))
        ok.keyEquivalent = "\r"
        let buttons = NSStackView(views: [cancel, ok])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        // 约束摆位（不用 NSStackView 的 edgeInsets：弹出框给的宽度不够时它先压掉边距，地址框贴到边上）
        let box = NSView()
        for v in [title, field, buttons] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(v)
        }
        let m: CGFloat = 16
        fieldHeight = field.heightAnchor.constraint(equalToConstant: fieldHeightFor(url))
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: box.topAnchor, constant: 14),
            title.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: m),
            field.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 8),
            field.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: m),
            field.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -m),
            fieldHeight!,
            buttons.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 12),
            buttons.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -m),
            buttons.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -14),
        ])
        field.delegate = self
        view = box
        preferredContentSize = box.fittingSize
    }

    private var fieldHeight: NSLayoutConstraint?

    /// 地址框按内容折几行就多高（1～4 行，再多就在框里滚）。
    private func fieldHeightFor(_ text: String) -> CGFloat {
        func height(_ str: String) -> CGFloat {
            guard let cell = field.cell?.copy() as? NSTextFieldCell else { return 22 }
            cell.stringValue = str
            return cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: Self.width, height: 10_000)).height
        }
        let one = height(" ")
        let line = field.font.map { NSLayoutManager().defaultLineHeight(for: $0) } ?? 14
        return min(height(text.isEmpty ? " " : text), one + line * 3)
    }

    /// 地址框的宽度（够一行放下大半条习题短链接；长的折行）。
    static let width: CGFloat = 360

    @objc private func cancel() { popover.performClose(nil) }

    /// 打字时地址框跟着长高 / 变矮。
    func controlTextDidChange(_ obj: Notification) {
        let h = fieldHeightFor(field.stringValue)
        guard let c = fieldHeight, c.constant != h else { return }
        c.constant = h
        preferredContentSize = view.fittingSize
    }

    @objc private func commit() {
        if let editor { Self.apply(field.stringValue, replacing: url, at: urlRange, in: editor) }
        popover.performClose(nil)
    }

    func popoverDidClose(_ notification: Notification) {
        if Self.current === self { Self.current = nil }
    }

    /// 把新地址写回去。没变 / 空的不写；弹框开着时正文那一段被改掉了（别处同步进来）也不写——范围已经不是那个地址了。
    /// 空格写成 `%20`（`[文字](地址)` 的地址里不能有空格）。返回写了没有。
    @discardableResult
    static func apply(_ input: String, replacing old: String, at range: NSRange, in editor: MarkdownEditorView) -> Bool {
        let url = input.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: " ", with: "%20")
        guard !url.isEmpty, url != old else { return false }
        let text = editor.text as NSString
        guard NSMaxRange(range) <= text.length, text.substring(with: range) == old else {
            NSSound.beep()
            return false
        }
        editor.replace(range, with: url)
        return true
    }
}
