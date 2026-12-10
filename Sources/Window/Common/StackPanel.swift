import AppKit
import UniCore

// 弹出框 / sheet 共用的纵向面板基类与小控件（清理方案 T14：原来基类在 `Panels/ToolbarPanels.swift`、
// 小控件 `SheetKit` 在 `Sheets/NoteSheets.swift`，各 sheet 还各抄一份内容宽）。

/// 纵向排版的小面板基类：一列控件，定宽，高度按内容；内容一变就重算 `preferredContentSize`。
class StackPanelController: NSViewController {
    let stack = NSStackView()
    let width: CGFloat
    let inset: CGFloat
    /// 内容宽（去掉两边留白）。原来十几个子类各抄一份 `private var inner`（清理方案 T14 / WF 三·B1）。
    var inner: CGFloat { width - inset * 2 }

    init(width: CGFloat, inset: CGFloat = 14) {
        self.width = width
        self.inset = inset
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func loadView() {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset)
        stack.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(stack)
        // 底边只给次高优先级：当 sheet 用时窗口按内容定高；当弹出框用时尺寸归弹出框，不和它顶
        let bottom = stack.bottomAnchor.constraint(equalTo: v.bottomAnchor)
        bottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: v.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            stack.topAnchor.constraint(equalTo: v.topAnchor),
            stack.widthAnchor.constraint(equalToConstant: width),
            bottom,
        ])
        view = v
    }

    /// 内容变了：按新内容算高度（弹出框会跟着变）。
    func resize() {
        view.layoutSubtreeIfNeeded()
        let h = stack.fittingSize.height
        let s = NSSize(width: width, height: h)
        if preferredContentSize != s { preferredContentSize = s }
        // 当 sheet 用时窗口跟着内容变高变矮（弹出框自己会跟 `preferredContentSize`）
        if let w = view.window, w.sheetParent != nil, w.contentLayoutRect.size != s { w.setContentSize(s) }
    }

    // 控件小工具

    func headline(_ s: String) -> NSTextField { SheetKit.headline(s) }

    func caption(_ s: String, color: NSColor = .labelColor) -> NSTextField {
        let t = NSTextField(wrappingLabelWithString: s)
        t.font = .preferredFont(forTextStyle: .caption1)
        t.textColor = color
        t.preferredMaxLayoutWidth = inner
        t.isSelectable = false
        return t
    }

    func separator() -> NSBox {
        let b = NSBox()
        b.boxType = .separator
        b.translatesAutoresizingMaskIntoConstraints = false
        b.widthAnchor.constraint(equalToConstant: width - inset * 2).isActive = true
        return b
    }

    /// 横排一行（左右撑满）。
    func row(_ views: [NSView], spacing: CGFloat = 8) -> NSStackView {
        let r = NSStackView(views: views)
        r.orientation = .horizontal
        r.spacing = spacing
        r.translatesAutoresizingMaskIntoConstraints = false
        r.widthAnchor.constraint(equalToConstant: width - inset * 2).isActive = true
        return r
    }

    func spacer() -> NSView {
        let v = NSView()
        v.setContentHuggingPriority(.init(1), for: .horizontal)
        return v
    }
}

/// 弹窗里的几样通用小控件。
enum SheetKit {
    static func headline(_ s: String) -> NSTextField {
        let t = NSTextField(labelWithString: s)
        t.font = .preferredFont(forTextStyle: .headline)
        return t
    }

    static func secondary(_ s: String) -> NSTextField {
        let t = NSTextField(labelWithString: s)
        t.font = .preferredFont(forTextStyle: .callout)
        t.textColor = .labelColor   // sheet 是材质底：次一级靠字号，别用次要色（红线 ④，决策 8）
        return t
    }

    static func spacer() -> NSView {
        let v = NSView()
        v.setContentHuggingPriority(.init(1), for: .horizontal)
        return v
    }

    static func hrow(_ views: [NSView], width: CGFloat, spacing: CGFloat = 8) -> NSStackView {
        let r = NSStackView(views: views)
        r.spacing = spacing
        r.translatesAutoresizingMaskIntoConstraints = false
        r.widthAnchor.constraint(equalToConstant: width).isActive = true
        return r
    }

    static func fixed(_ v: NSView, width: CGFloat? = nil, height: CGFloat? = nil) -> NSView {
        v.translatesAutoresizingMaskIntoConstraints = false
        if let width { v.widthAnchor.constraint(equalToConstant: width).isActive = true }
        if let height { v.heightAnchor.constraint(equalToConstant: height).isActive = true }
        return v
    }

    /// 「展开方式」三选一（点开 / 悬停 / 始终）。
    static func displayControl(_ d: NoteDisplay) -> NSSegmentedControl {
        let c = NSSegmentedControl(labels: [L("On tap"), L("On hover"), L("Always")], trackingMode: .selectOne,
                                   target: nil, action: nil)
        c.selectedSegment = [NoteDisplay.tap, .hover, .always].firstIndex(of: d) ?? 0
        return c
    }

    static func display(of c: NSSegmentedControl) -> NoteDisplay {
        [NoteDisplay.tap, .hover, .always][max(0, min(2, c.selectedSegment))]
    }

    /// 底部按钮：取消（Esc）+ 主按钮（⌘↩，强调色）。
    static func cancelButton(_ target: AnyObject, _ action: Selector) -> NSButton {
        let b = NSButton(title: L("Cancel"), target: target, action: action)
        b.keyEquivalent = "\u{1b}"
        return b
    }

    static func primaryButton(_ title: String, _ target: AnyObject, _ action: Selector) -> NSButton {
        let b = NSButton(title: title, target: target, action: action)
        b.keyEquivalent = "\r"
        b.keyEquivalentModifierMask = .command
        b.bezelColor = .controlAccentColor
        return b
    }

    /// 实心色点图（弹出菜单项的图标用）。
    static func dot(_ color: NSColor, size: CGFloat = 10) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { r in
            color.setFill()
            NSBezierPath(ovalIn: r).fill()
            return true
        }
    }
}
