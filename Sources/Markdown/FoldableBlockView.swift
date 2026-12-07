import AppKit
import UniAnim
import UniCore

// 笔记编辑区里 ```grapher / ```anim 块的折叠（`GRAPHER-BLOCK-PLAN.md §8`，用户 2026-12-07 定：默认展开、记住状态）。
// 块上方一条标题栏（系统展开三角 + 标题），点标题栏任何地方收起 / 展开；收起时只剩这一条。
// 状态记在 `FencedBlockFold`（不改正文）。只读处（气泡、Agent 回复）不折叠，照旧直接画图。

enum NoteBlockTitle {
    /// 标题栏上的字：anim 块用它写的 `title`，没写或 grapher 块用种类名。
    static func title(language: String, source: String) -> String {
        if language.lowercased() == AnimText.language,
           let t = AnimText.parse(source).title?.trimmingCharacters(in: .whitespaces), !t.isEmpty {
            return t
        }
        return language.lowercased() == AnimText.language ? L("Step-by-step animation") : L("Function graph")
    }
}

/// 标题栏 + 块的可操作视图。收起时内容视图只藏起来不拆（函数图形转到一半的视角、动画播到第几步都在它身上）。
final class FoldableBlockView: NSView {
    /// 标题栏高（pt）。引擎问高度时：收起 = 它，展开 = 它 + 内容高。
    static let headerHeight: CGFloat = 24

    let content: NSView
    private let toggle = NSButton()
    private let label: NSTextField
    private(set) var collapsed: Bool
    /// 用户点了收起 / 展开（参数 = 收起后的状态）。由块的提供者记状态、让引擎重新量这一块。
    var onToggle: ((Bool) -> Void)?

    init(title: String, content: NSView, collapsed: Bool) {
        self.content = content
        self.collapsed = collapsed
        label = NSTextField(labelWithString: title)
        super.init(frame: .zero)
        toggle.bezelStyle = .disclosure
        toggle.setButtonType(.pushOnPushOff)
        toggle.title = ""
        toggle.target = self
        toggle.action = #selector(toggled)
        toggle.setAccessibilityLabel(title)
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        addSubview(toggle)
        addSubview(label)
        addSubview(content)
        apply()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override var isFlipped: Bool { true }

    private var headerRect: NSRect { NSRect(x: 0, y: 0, width: bounds.width, height: Self.headerHeight) }

    override func layout() {
        super.layout()
        let h = Self.headerHeight
        let t = toggle.fittingSize
        toggle.frame = NSRect(x: 0, y: ((h - t.height) / 2).rounded(), width: t.width, height: t.height)
        let l = label.fittingSize
        let x = toggle.frame.maxX + 2
        label.frame = NSRect(x: x, y: ((h - l.height) / 2).rounded(), width: max(0, min(l.width, bounds.width - x)), height: l.height)
        content.frame = NSRect(x: 0, y: h, width: bounds.width, height: max(0, bounds.height - h))
    }

    private func apply() {
        toggle.state = collapsed ? .off : .on
        content.isHidden = collapsed
        needsLayout = true
    }

    // 标题栏里（三角本身除外）的点击都落到这里：不交给编辑区（编辑区会把光标放进块的源码）。按下与松开都在标题栏里才算一次。
    private var pressedInHeader = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        if headerRect.contains(p), !toggle.frame.contains(p) { return self }
        return super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) {
        pressedInHeader = headerRect.contains(convert(event.locationInWindow, from: nil))
        if !pressedInHeader { super.mouseDown(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        guard pressedInHeader else { super.mouseUp(with: event); return }
        pressedInHeader = false
        guard headerRect.contains(convert(event.locationInWindow, from: nil)) else { return }
        toggle.state = toggle.state == .on ? .off : .on
        toggled()
    }

    @objc private func toggled() {
        let nowCollapsed = toggle.state == .off
        guard nowCollapsed != collapsed else { return }
        collapsed = nowCollapsed
        apply()
        onToggle?(collapsed)
    }
}
