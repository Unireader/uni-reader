import Combine
import PDFKit
import UIKit
import UniCore

/// 共用的 `ScratchPadNSView+Selection`（纸上框选）按这个名字扩展。
typealias ScratchPadNSView = ScratchPadView

/// 一张草稿纸：无限大的画布，可以把锚定的那一页垫在下面。
///
/// 画布坐标、视口与软边界在 `ScratchViewport` / `ScratchBounds`，笔迹分块位图、底纹、页图、框选图层和框选规则
/// 与 Mac 的 `ScratchPadNSView` 编的是同一批文件；这里只有触摸、惯性和取页图。
/// 视口是本机的瞬态，不落库：打开总是回到画布原点（建它的那一处）。
@MainActor
final class ScratchPadView: UIView, InkSurface, UIGestureRecognizerDelegate, UIEditMenuInteractionDelegate {
    let app = AppModel.shared
    let session: DocSession
    let padID: UUID
    private let docKey: String
    weak var workspace: WorkspaceManager?

    var tool: ReaderTool = .write { didSet { toolChanged(); if oldValue != tool { onToolChange() } } }
    var pen = PenPresets.defaults[0]
    var fingerDraws = false { didSet { toolChanged() } }
    var onToolChange: () -> Void = {}

    var vp = ScratchViewport()
    private(set) var didPlace = false
    private let grid = ScratchGridCALayer()
    private let pageLayer = ScratchPageCALayer()
    private let inkLayer = ScratchInkTilesLayer()
    private let liveLayer = ScratchInkCALayer()
    let lassoLayer = ScratchLassoCALayer()

    // 框选（成员含义同 Mac 版同名成员）
    var dragStartView: CGPoint = .zero
    var cursor: CGPoint?
    var lassoPath: [CGPoint]?
    var lassoSel: (ids: Set<UUID>, bounds: CGRect)?
    var lassoGhost: CGSize = .zero
    var lassoScale: LassoScale?
    private var lassoDrag: (mode: LassoDragMode, moved: Bool, had: Bool)?

    /// 画板才有图；草稿纸没有。
    var standalone: Bool { false }
    var images: [BoardImage] { [] }

    private let inkGesture = InkGestureRecognizer()
    private let pan = UIPanGestureRecognizer()
    private let pinch = UIPinchGestureRecognizer()
    private var editMenu: UIEditMenuInteraction?
    /// 惯性：松手时的速度（屏幕点 / 秒）。
    private var velocity: CGPoint?
    private var anim: (from: ScratchViewport, to: ScratchViewport, start: CFTimeInterval)?
    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval = 0
    private var bag = Set<AnyCancellable>()

    private lazy var pageSlots: PageImageSlots = {
        let s = PageImageSlots(clientID: "scratchpad-\(session.id)", kind: .scratch, policy: .steps(PageWidthPolicy.ladder))
        s.apply = { [weak self] _, img in
            self?.pageImageWidth = img?.width ?? 0
            self?.layoutPage()
        }
        return s
    }()
    private var pageImageWidth = 0

    init(session: DocSession, padID: UUID, workspace: WorkspaceManager) {
        self.session = session
        self.padID = padID
        self.workspace = workspace
        docKey = session.displayKey.isEmpty ? "untitled" : session.displayKey
        super.init(frame: .zero)
        clipsToBounds = true
        for l in [grid, pageLayer, inkLayer, liveLayer, lassoLayer] as [CALayer] { layer.addSublayer(l) }
        installGestures()
        session.$scratchStrokes.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.strokesChanged() }.store(in: &bag)
        session.$scratchLive.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refreshLive() }.store(in: &bag)
        session.$scratchPads.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.padChanged() }.store(in: &bag)
        padChanged()
        strokesChanged()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    // MARK: 状态

    var pad: ScratchPad? { session.scratchPads.first { $0.id == padID } }
    var strokes: [InkStroke] { session.strokes(pad: padID) }
    private var gridInk: UIColor { (pad?.inkIsDark ?? true) ? .black : .white }
    private var scale: CGFloat { max(1, traitCollection.displayScale) }
    private var pageRect: CGRect { pad.map { $0.pageRect(aspect: session.pageAspect($0.anchorPage)) } ?? .zero }
    private var showsPage: Bool { pad.map { $0.showPage && session.pdf?.page(at: $0.anchorPage) != nil } ?? false }
    var contentBounds: CGRect? {
        let ink = session.inkBounds(pad: padID)
        return showsPage ? ink.map { $0.union(pageRect) } ?? pageRect : ink
    }

    private func padChanged() {
        guard let p = pad else { return }
        backgroundColor = p.bg.nsColor
        grid.pattern = p.pattern
        grid.ink = gridInk
        grid.setNeedsDisplay()
        refreshPageImage()
        layoutPage()
    }

    private func strokesChanged() {
        inkLayer.setStrokes(strokes)
        if didPlace { inkLayer.update(viewport: vp, size: bounds.size, scale: scale) }
        // 选中的可能刚被撤销 / 擦掉
        if let sel = lassoSel {
            let alive = Set(strokes.map(\.id)).intersection(sel.ids)
            if alive.isEmpty { lassoSel = nil } else if alive.count != sel.ids.count { lassoSel = (alive, sel.bounds) }
        }
        refreshLasso()
    }

    private func refreshLive() {
        liveLayer.strokes = session.scratchLive.flatMap { $0.padId == padID ? [$0] : nil } ?? []
        redraw(liveLayer, empty: liveLayer.isEmpty)
    }

    // MARK: 布局与视口

    override func layoutSubviews() {
        super.layoutSubviews()
        let old = grid.bounds.size, now = bounds.size
        guard now.width > 1, now.height > 1 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [grid, inkLayer, liveLayer, lassoLayer] as [CALayer] {
            l.contentsScale = scale   // 自己加的图层不会跟着屏幕倍率走，不设就是糊的
            l.frame = bounds
        }
        CATransaction.commit()
        if !didPlace {
            didPlace = true
            vp = .centeredOnOrigin(viewport: now)
        } else if old != now {
            vp.origin.x += (old.width - now.width) / (2 * vp.zoom)   // 旋转 / 分屏：画布中心不动
            vp.origin.y += (old.height - now.height) / (2 * vp.zoom)
            clampViewport()
        }
        viewportChanged()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window == nil else { return }
        stopMotion()
        pageSlots.stopWanting()
        PageHoldings.shared.remove(client: "scratchpad-\(session.id)")
        inkLayer.release()
    }

    private func clampViewport() { vp = ScratchBounds.clamp(vp, content: contentBounds, viewport: bounds.size) }

    private func viewportChanged() {
        grid.viewport = vp
        grid.setNeedsDisplay()
        inkLayer.update(viewport: vp, size: bounds.size, scale: scale)
        liveLayer.viewport = vp
        redraw(liveLayer, empty: liveLayer.isEmpty)
        layoutPage()
        refreshPageImage()
        refreshLasso()
    }

    private func layoutPage() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        pageLayer.isHidden = !showsPage
        guard showsPage else { return }
        let r = pageRect, z = vp.zoom
        pageLayer.set(image: pageSlots.images[0],
                      frame: CGRect(x: (r.minX - vp.origin.x) * z, y: (r.minY - vp.origin.y) * z, width: r.width * z, height: r.height * z), ink: gridInk)
    }

    private func wantedPageKey() -> RenderKey? {
        guard let p = pad, p.showPage else { return nil }
        return PageRenderEngine.baseKey(doc: docKey, page: p.anchorPage,
                                        pixelWidth: pageSlots.width(for: ScratchPad.pageRefWidth * Double(vp.zoom * scale)), night: false)
    }

    private func refreshPageImage() {
        guard didPlace else { return }
        guard let p = pad, showsPage, let pdf = session.pdf, let key = wantedPageKey(), let w = key.baseWidth else {
            pageSlots.removeAll()
            pageImageWidth = 0
            return
        }
        guard w != pageImageWidth || pageSlots.images[0] == nil else { return }
        pageSlots.want([key])
        pageSlots.request(.init(key: key, doc: pdf, index: p.anchorPage, pixelWidth: w, night: false, align: session.pageAlign(p.anchorPage)), page: 0,
                          current: { [weak self] _ in self?.wantedPageKey() }, written: {})
    }

    func recenter() { animate(to: .centeredOnOrigin(viewport: bounds.size)) }
    func fitContent() { animate(to: ScratchBounds.fit(content: contentBounds, viewport: bounds.size)) }

    // MARK: 逐帧：惯性、回中过渡（没活了就停）

    private func animate(to target: ScratchViewport) {
        velocity = nil
        anim = (vp, target, CACurrentMediaTime())
        startLink()
    }

    private func startLink() {
        guard link == nil else { return }
        let l = CADisplayLink(target: LinkTarget { [weak self] in self?.frameStep() }, selector: #selector(LinkTarget.step))
        l.add(to: .main, forMode: .common)
        lastFrame = CACurrentMediaTime()
        link = l
    }

    func stopMotion() {
        velocity = nil
        anim = nil
        link?.invalidate()
        link = nil
    }

    var isMoving: Bool { link != nil }

    private func frameStep() {
        let now = CACurrentMediaTime(), dt = min(0.05, now - lastFrame)
        lastFrame = now
        if let a = anim {
            let t = min(1, (now - a.start) / 0.25), e = 1 - pow(1 - t, 3)
            vp = ScratchViewport(origin: CGPoint(x: a.from.origin.x + (a.to.origin.x - a.from.origin.x) * e, y: a.from.origin.y + (a.to.origin.y - a.from.origin.y) * e),
                                 zoom: a.from.zoom + (a.to.zoom - a.from.zoom) * e)
            if t >= 1 { anim = nil }
            viewportChanged()
        } else if let v = velocity {
            let before = vp
            moveBy(CGPoint(x: v.x * dt, y: v.y * dt))
            let k = pow(Double(UIScrollView.DecelerationRate.normal.rawValue), dt * 1000)   // 和系统滚动同一个衰减
            velocity = hypot(v.x, v.y) * k < 12 || vp == before ? nil : CGPoint(x: v.x * k, y: v.y * k)
        }
        if anim == nil, velocity == nil { link?.invalidate(); link = nil }
    }

    /// 内容跟着手指走 `d`（屏幕点）。
    func moveBy(_ d: CGPoint) {
        vp.origin.x -= d.x / vp.zoom
        vp.origin.y -= d.y / vp.zoom
        clampViewport()
        viewportChanged()
    }

    func zoomBy(_ f: CGFloat, at p: CGPoint) {
        vp = vp.zoomed(by: f, anchorScreen: p)
        clampViewport()
        viewportChanged()
    }

    // MARK: 手势

    private func installGestures() {
        inkGesture.onBegin = { [weak self] t in self.map { $0.beginStroke($0.points(t)) } ?? false }
        inkGesture.onMove = { [weak self] t in self.map { $0.moveStroke($0.points(t)) } }
        inkGesture.onEnd = { [weak self] cancelled in self?.endStroke(cancelled: cancelled) }
        pan.addTarget(self, action: #selector(panned))
        pinch.addTarget(self, action: #selector(pinched))
        for g in [inkGesture, pan, pinch] { g.delegate = self; addGestureRecognizer(g) }
        let menu = UIEditMenuInteraction(delegate: self)
        addInteraction(menu)
        editMenu = menu
        toolChanged()
    }

    private func toolChanged() {
        let drawing = tool != .read
        let pencil = NSNumber(value: UITouch.TouchType.pencil.rawValue), direct = NSNumber(value: UITouch.TouchType.direct.rawValue)
        inkGesture.isEnabled = drawing
        inkGesture.allowedTouchTypes = fingerDraws ? [pencil, direct] : [pencil]
        pan.allowedTouchTypes = drawing ? [direct] : [pencil, direct]
        pan.minimumNumberOfTouches = drawing && fingerDraws ? 2 : 1
        if tool != .lasso { clearLassoSelection() }
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        switch g.state {
        case .began: stopMotion()
        case .changed:
            moveBy(g.translation(in: self))
            g.setTranslation(.zero, in: self)
        case .ended:
            let v = g.velocity(in: self)
            guard pinch.state != .changed, hypot(v.x, v.y) > 80 else { return }
            velocity = v
            startLink()
        default: break
        }
    }

    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        if g.state == .began { stopMotion() }
        guard g.state == .changed else { return }
        zoomBy(g.scale, at: g.location(in: self))
        g.scale = 1
    }

    // MARK: 写 / 擦 / 框选（采样点是视图坐标 + 压感；手势与自测都喂它）

    typealias Sample = (at: CGPoint, pressure: Double, isPencil: Bool)

    private func points(_ touches: [UITouch]) -> [Sample] {
        touches.map { ($0.preciseLocation(in: self), ReaderView.pressure($0), $0.type == .pencil) }
    }

    private func ink(_ s: Sample) -> InkPoint {
        let c = vp.toCanvas(s.at)
        return InkPoint(Double(c.x), Double(c.y), s.pressure)
    }

    func beginStroke(_ s: [Sample]) -> Bool {
        guard didPlace, tool != .read, let first = s.first else { return false }
        stopMotion()
        if first.isPencil { pan.isEnabled = false }   // 笔写着的时候手掌蹭到屏幕不许平移
        switch tool {
        case .lasso:
            let had = lassoSel != nil
            dragStartView = first.at
            lassoDrag = (lassoBeginMode(at: first.at), false, had)
            editMenu?.dismissMenu()
        case .erase: erase(s)
        default: session.scratchBegin(pad: padID, color: pen.color, width: pen.width, type: pen.type, points: s.map(ink))
        }
        return true
    }

    func moveStroke(_ s: [Sample]) {
        if let d = lassoDrag {
            guard let last = s.last else { return }
            if !d.moved, hypot(last.at.x - dragStartView.x, last.at.y - dragStartView.y) <= 4 { return }   // 点一下总会抖几个点
            lassoDrag?.moved = true
            for x in s { lassoDragged(d.mode, to: x.at, shift: false) }
        } else if tool == .erase {
            erase(s)
        } else if let end = session.scratchLive?.points.last {
            session.scratchAppend(s.map(ink).filter { $0.x != end.x || $0.y != end.y })
        }
    }

    func endStroke(cancelled: Bool) {
        if !pan.isEnabled { pan.isEnabled = true }
        if let d = lassoDrag {
            lassoDrag = nil
            if cancelled { lassoPath = nil; lassoGhost = .zero; lassoScale = nil; refreshLasso(); return }
            lassoEnded(d.mode)
            if lassoSel != nil {
                if d.mode == .select || !d.moved { present(menu: "lasso", at: dragStartView) }
            } else if !d.moved, !d.had, InkClipboard.hasInk() {
                present(menu: "paste", at: dragStartView)
            }
            return
        }
        if cancelled { session.scratchCancel() } else { session.scratchEnd() }
        session.scratchUndo.seal()   // 一次拖动里的擦除并成一步撤销
    }

    private func erase(_ s: [Sample]) {
        session.scratchErase(s.map(ink), radius: InkPrefs.eraserRadius, wholeStroke: InkPrefs.eraserMode == .stroke)
    }

    // MARK: 菜单

    private func present(menu id: String, at p: CGPoint) {
        editMenu?.presentEditMenu(with: UIEditMenuConfiguration(identifier: id as NSString, sourcePoint: p))
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        if configuration.identifier as? String == "paste" {
            let p = configuration.sourcePoint
            return UIMenu(children: [UIAction(title: L("Paste")) { [weak self] _ in self?.cursor = p; self?.pasteInk() }])
        }
        return UIMenu(children: [
            UIAction(title: L("Cut")) { [weak self] _ in self?.cutLassoSelection() },
            UIAction(title: L("Copy")) { [weak self] _ in self?.copyLassoSelection() },
            UIAction(title: L("Delete"), attributes: .destructive) { [weak self] _ in self?.deleteLassoSelection() },
        ])
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration) -> CGRect {
        let at = CGRect(origin: configuration.sourcePoint, size: .zero)
        guard configuration.identifier as? String == "lasso", let b = lassoLayer.box else { return at }
        let r = b.insetBy(dx: 0, dy: -12).intersection(bounds)
        return r.isNull ? at : r
    }
}

/// `CADisplayLink` 会强引用它的目标：中间隔一层。
private final class LinkTarget: NSObject {
    let body: () -> Void
    init(_ body: @escaping () -> Void) { self.body = body }
    @objc func step() { body() }
}
