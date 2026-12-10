import AppKit
import UniCore

/// 浮在阅读区上的小卡片（参考窗覆盖层 / 跳转历史共用，AppKit 版）：系统玻璃底（`GlassShell`，边和阴影由系统画，决策 9），
/// 标题条拖动移动，左 / 上边缘与左上角拖动改尺寸（透明热区，只换指针，不画任何图标——系统窗口也是这样）。
///
/// 尺寸与摆位见 `FloatingCardGeometry`（UniCore）：`geometry` 是用户想要的，只在拖动 / 改尺寸**松手**时改并经 `onCommit` 写回模型
/// （拖动期间只动显示用的本地量：每帧写 `@Published` 会让别的订阅者每帧重算）。容器变小（缩窗口、开侧栏）时显示按容器夹取，
/// 夹出来的结果**不写回**——原来写回并存盘，窗口临时变小一次，用户选的尺寸 / 位置就永久变小了（清理方案 P0-15）。
final class FloatingCardView: NSView {
    static let corner: CGFloat = 12
    static let edge: CGFloat = 5

    /// 标题条（拖它移动）与内容区，由使用方往里放东西。
    let header = CardHeaderView()
    let body = FlippedView()
    var headerHeight: CGFloat = 30 { didSet { needsLayout = true } }
    var footerHeight: CGFloat = 0 { didSet { needsLayout = true } }
    let footer = FlippedView()

    /// 用户想要的尺寸与摆位（换了模型里的值就整个赋进来，再 `place(in:)`）。
    var geometry: FloatingCardGeometry
    /// 拖动 / 改尺寸松手：把用户新定的尺寸与摆位写回模型并存盘。只有这时调。
    var onCommit: (FloatingCardGeometry) -> Void = { _ in }
    /// 此刻显示的尺寸（容器小时比 `geometry.size` 小）。
    private(set) var shownSize: CGSize = .zero
    private var shownOffset: CGSize = .zero

    private let content = FlippedView()
    private lazy var shell = GlassShell(content: content, cornerRadius: Self.corner)
    private let topLine = NSBox()
    private let bottomLine = NSBox()
    private let left = EdgeHandle(horizontal: true, vertical: false)
    private let top = EdgeHandle(horizontal: false, vertical: true)
    private let corner = EdgeHandle(horizontal: true, vertical: true)
    private var container: CGSize = .zero

    override var isFlipped: Bool { true }

    init(geometry: FloatingCardGeometry) {
        self.geometry = geometry
        super.init(frame: .zero)
        wantsLayer = true
        topLine.boxType = .separator
        bottomLine.boxType = .separator
        addSubview(shell)   // 内容在翻转容器 `content` 里（玻璃自己贴满它），标题条在顶部
        for v in [header, topLine, body, bottomLine, footer] as [NSView] { content.addSubview(v) }
        for h in [left, top, corner] { content.addSubview(h) }

        header.onDrag = { [weak self] d, phase in self?.moveDrag(d, phase) }
        for h in [left, top, corner] {
            h.onDrag = { [weak self, weak h] d, phase in
                guard let self, let h else { return }
                self.resizeDrag(d, phase, horizontal: h.horizontal, vertical: h.vertical)
            }
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    /// 显隐：淡入 / 淡出 0.16 秒（三张卡片与参考窗气泡共用，清理方案 T14：原来各写一遍）。
    /// 淡出结束时再问一次 `stillHidden`——期间又要显示了就别藏（快速开关时不闪没）。
    static func fade(_ v: NSView, show: Bool, stillHidden: @escaping () -> Bool = { true }) {
        if show {
            v.alphaValue = 0
            v.isHidden = false
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            v.animator().alphaValue = show ? 1 : 0
        }, completionHandler: {
            MainActor.assumeIsolated { if !show, stillHidden() { v.isHidden = true } }
        })
    }

    /// 标题条上的标题字：材质底上一律 `labelColor`（红线 ④），太长就截断、先让出地方给按钮。
    static func titleLabel(truncating mode: NSLineBreakMode) -> NSTextField {
        let t = NSTextField(labelWithString: "")
        t.font = .preferredFont(forTextStyle: .callout)
        t.textColor = .labelColor
        t.lineBreakMode = mode
        t.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        t.setContentHuggingPriority(.init(1), for: .horizontal)
        return t
    }

    /// 在容器里摆好（容器每次布局都调）：按当前容器夹出显示的尺寸与摆位，不改 `geometry`。
    func place(in container: CGSize) {
        self.container = container
        guard container.width > 0, container.height > 0 else { return }
        (shownSize, shownOffset) = geometry.shown(in: container)
        applyFrame()
    }

    private func applyFrame() {
        frame = FloatingCardGeometry.frame(size: shownSize, offset: shownOffset, in: container)
    }

    override func layout() {
        super.layout()
        let b = bounds
        shell.frame = b
        header.frame = NSRect(x: 0, y: 0, width: b.width, height: headerHeight)
        topLine.frame = NSRect(x: 0, y: headerHeight, width: b.width, height: 1)
        let fh = footerHeight
        footer.isHidden = fh == 0
        bottomLine.isHidden = fh == 0
        footer.frame = NSRect(x: 0, y: b.height - fh, width: b.width, height: fh)
        bottomLine.frame = NSRect(x: 0, y: b.height - fh - 1, width: b.width, height: 1)
        body.frame = NSRect(x: 0, y: headerHeight + 1, width: b.width,
                            height: max(0, b.height - headerHeight - 1 - (fh > 0 ? fh + 1 : 0)))
        let e = Self.edge
        left.frame = NSRect(x: 0, y: 0, width: e, height: b.height)
        top.frame = NSRect(x: 0, y: 0, width: b.width, height: e)
        corner.frame = NSRect(x: 0, y: 0, width: e * 3, height: e * 3)
    }

    // MARK: 拖动（基准在起手时定死：位移是相对起点的累计量）

    private var baseOffset: CGSize = .zero
    private var baseSize: CGSize = .zero

    /// 移动：松手只记摆位（尺寸还是用户原来要的，容器小时显示的那个夹小值不算数）。
    private func moveDrag(_ d: CGSize, _ phase: EdgeHandle.Phase) {
        switch phase {
        case .began: baseOffset = shownOffset
        case .changed:
            shownOffset = FloatingCardGeometry.clampOffset(CGSize(width: baseOffset.width + d.width, height: baseOffset.height + d.height),
                                                          size: shownSize, in: container)
            applyFrame()
        case .ended:
            geometry.offset = shownOffset
            onCommit(geometry)
        }
    }

    /// 往左上拖 = 变大（取负），右下角固定不动。松手记下新尺寸与（重新夹过的）摆位。
    private func resizeDrag(_ d: CGSize, _ phase: EdgeHandle.Phase, horizontal: Bool, vertical: Bool) {
        switch phase {
        case .began: baseSize = shownSize
        case .changed:
            shownSize = FloatingCardGeometry.clampSize(CGSize(width: baseSize.width - (horizontal ? d.width : 0),
                                                              height: baseSize.height - (vertical ? d.height : 0)),
                                                       min: geometry.minSize, in: container)
            applyFrame()
        case .ended:
            shownOffset = FloatingCardGeometry.clampOffset(shownOffset, size: shownSize, in: container)
            applyFrame()
            geometry.size = shownSize
            geometry.offset = shownOffset
            onCommit(geometry)
        }
    }
}

/// 可拖动的透明热区：回调「相对起点的累计位移」（y 向下为正）。改尺寸的边缘热区带对应的指针。
class EdgeHandle: NSView {
    enum Phase { case began, changed, ended }
    let horizontal: Bool
    let vertical: Bool
    var onDrag: (CGSize, Phase) -> Void = { _, _ in }
    private var start: NSPoint?

    init(horizontal: Bool, vertical: Bool) {
        self.horizontal = horizontal
        self.vertical = vertical
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override var isFlipped: Bool { true }

    override func resetCursorRects() {
        let pos: NSCursor.FrameResizePosition = horizontal && vertical ? .topLeft : (horizontal ? .left : .top)
        addSafeCursorRect(bounds, cursor: .frameResize(position: pos, directions: .all))
    }

    override func mouseDown(with event: NSEvent) {
        start = event.locationInWindow
        onDrag(.zero, .began)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let s = start else { return }
        let p = event.locationInWindow
        onDrag(CGSize(width: p.x - s.x, height: -(p.y - s.y)), .changed)   // 窗口坐标 y 向上，翻成向下
    }
    override func mouseUp(with event: NSEvent) {
        guard start != nil else { return }
        start = nil
        onDrag(.zero, .ended)
    }
}

/// 卡片标题条：空白处（含纯文字标签）拖动 = 移动卡片；按钮照常吃点击。
final class CardHeaderView: EdgeHandle {
    init() { super.init(horizontal: false, vertical: false) }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }
    override func resetCursorRects() {}
}

/// 卡片标题条上的小图标按钮：无边框、主色（材质底上别用次要色，红线）、20×20。
final class CardIconButton: NSButton {
    private var handler: () -> Void = {}

    convenience init(_ symbol: String, _ tip: String, _ action: @escaping () -> Void) {
        self.init(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .regular))
        imagePosition = .imageOnly
        isBordered = false
        contentTintColor = .labelColor
        toolTip = tip
        handler = action
        target = self
        self.action = #selector(fire)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        widthAnchor.constraint(equalToConstant: 20).isActive = true
        heightAnchor.constraint(equalToConstant: 20).isActive = true
    }

    @objc private func fire() { handler() }
}

/// 浮层的容器：铺满阅读区，自己不吃鼠标（空白处透到下面的阅读区），只摆里面的卡片。
final class FloatingLayerView: NSView {
    var onLayout: (CGSize) -> Void = { _ in }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let v = super.hitTest(point)
        return v === self ? nil : v
    }
    override func layout() {
        super.layout()
        onLayout(bounds.size)
    }
}
