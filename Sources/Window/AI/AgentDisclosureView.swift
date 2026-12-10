import AppKit
import MarkdownEngineNative
import UniCore

/// 折叠块：一行表头 + 点开才看得见的正文（思考过程、工具输出共用）。
///
/// 原来是个构造函数，改成类是为了**思考过程也能就地更新**（它同样是流式来的，见 `StaticMarkdownView`），
/// 顺带把「展开着又来了新内容」时被折回去的毛病一起解决了。
///
/// 🔴 **折着时整条在约束引擎里只占它自己一个视图**（2026-10-10，见 `AgentRowView`）：Agent 记笔记时对话记录里
/// 绝大多数是这种条目（每次工具调用、每段思考各一条），原来每条套三层 `NSStackView`，条目一多每来一条都要
/// 重新求解一大片约束，整窗卡住。现在表头那一行按 frame 摆、高度按固有尺寸报；正文（工具输出最长 4000 字、
/// 思考过程的 Markdown）点开才装上、用约束接在表头下面，收起就摘掉，它身上的约束跟着一起摘。
/// 思考过程折着时照旧攒着流式文本，装上时由 `StaticMarkdownView.viewDidMoveToWindow` 补排。
@MainActor
final class AgentDisclosureView: NSView {
    private let toggle: NSButton
    private let body: NSView
    /// 正文是 Markdown 渲染的那一种（思考过程）；工具输出是等宽纯文本，这里是 nil。
    let markdown: StaticMarkdownView?
    /// 折叠箭头 + 表头，按 frame 摆在顶上。
    private let row: AgentRowView
    private var expanded: Bool { body.superview === self }

    /// - Parameter header: 表头那一行（折叠箭头右边的东西）。
    /// - Parameter body: 展开后显示的正文。
    init(header: NSView, body: NSView, markdown: StaticMarkdownView? = nil) {
        self.body = body
        self.markdown = markdown
        let toggle = NSButton()
        self.toggle = toggle
        row = AgentRowView([toggle, header], spacing: 2)
        super.init(frame: .zero)
        toggle.bezelStyle = .disclosure
        toggle.setButtonType(.pushOnPushOff)
        toggle.title = ""
        toggle.state = .off
        toggle.target = self
        toggle.action = #selector(toggled)
        body.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override var isFlipped: Bool { true }

    /// 折着：高度就是表头一行。展开：高度由正文那几条约束定，这里不报。
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: expanded ? NSView.noIntrinsicMetric : row.intrinsicContentSize.height)
    }

    override func layout() {
        super.layout()
        let s = row.intrinsicContentSize
        row.frame = NSRect(x: 0, y: 0, width: min(s.width, bounds.width), height: s.height)
    }

    // 点表头的字 / 图标也能展开、收起（不只是那个小箭头；2026-11-14 用户要）。表头里只有标签与图标，没有别的按钮：
    // 表头范围内（箭头本身除外）的点击都落到这里，按下与松开都在表头里才算一次点击。
    private var pressedInHeader = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        if row.frame.contains(p), !toggle.convert(toggle.bounds, to: self).contains(p) { return self }
        return super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) {
        pressedInHeader = row.frame.contains(convert(event.locationInWindow, from: nil))
        if !pressedInHeader { super.mouseDown(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        guard pressedInHeader else { super.mouseUp(with: event); return }
        pressedInHeader = false
        guard row.frame.contains(convert(event.locationInWindow, from: nil)) else { return }
        toggle.state = toggle.state == .on ? .off : .on
        toggled()
    }

    @objc private func toggled() {
        let open = toggle.state == .on
        guard open != expanded else { return }
        if open {
            addSubview(body)
            // 正文铺满整行宽（引擎要靠这个宽度排版；wrapping label 也靠它折行），接在表头下面 4pt
            NSLayoutConstraint.activate([
                body.topAnchor.constraint(equalTo: topAnchor, constant: row.intrinsicContentSize.height + 4),
                body.leadingAnchor.constraint(equalTo: leadingAnchor),
                body.trailingAnchor.constraint(equalTo: trailingAnchor),
                body.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        } else {
            body.removeFromSuperview()   // 它身上那几条约束跟着摘掉
        }
        invalidateIntrinsicContentSize()
    }

    /// 思考过程的新文本（流式）。
    func update(text: String) { markdown?.update(text: text) }

    /// 工具输出的新文本（流式；正文是 `AgentToolOutputView`）。折着时正文不在视图树里，只换文字、不排版。
    /// - Returns: 吃下了（正文不是工具输出就不管，调用方整条重建）。
    func update(plain text: String) -> Bool {
        guard let out = body as? AgentToolOutputView else { return false }
        out.update(text: text)
        return true
    }

    /// 表头的图标 + 标题这一行（思考过程用）。
    static func headerRow(title: String, symbol: String) -> NSView {
        let l = NSTextField(labelWithString: title)
        l.font = .preferredFont(forTextStyle: .callout)
        let i = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        return AgentRowView([i, l], spacing: 4)
    }
}
