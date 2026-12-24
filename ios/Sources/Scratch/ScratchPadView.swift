import Combine
import PDFKit
import UIKit
import UniCore
import UniStore

/// 共用的 `ScratchPadNSView+Selection`（纸上框选）按这个名字扩展。
typealias ScratchPadNSView = ScratchPadView

/// 一张草稿纸：无限大的画布，可以把锚定的那一页垫在下面。
///
/// 画布坐标、视口与软边界在 `ScratchViewport` / `ScratchBounds`，笔迹分块位图、底纹、页图、框选图层和框选规则
/// 与 Mac 的 `ScratchPadNSView` 编的是同一批文件；这里只有触摸、惯性和取页图。
/// 草稿纸的视口是瞬态：打开总是回到画布原点（建它的那一处）。
/// 画板（`standalone`）占一整个界面：能放图，能分页（页竖排、到底接着往上拉加一页），视口按本机记住——
/// 库里那份是给大屏记的，手机照着摆会对不上。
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
    private let pagesLayer = BoardPagesCALayer()
    private let pageLayer = ScratchPageCALayer()
    let imagesLayer = BoardImagesCALayer()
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

    var standalone: Bool { session.isBoard && session.board?.id == padID }
    var paged: Bool { standalone && session.isPagedBoard }
    /// 能选中、能挪的图；输入板上图只能看（Mac 不收）。
    var images: [BoardImage] { uplink == nil ? shownImages : [] }
    private var shownImages: [BoardImage] { standalone ? session.boardImages : [] }

    // 输入板（真源在 Mac）
    weak var uplink: InkUplink?
    /// 图从哪来；nil = 从工作区里读。
    var fetchImage: ((_ sha: String, _ done: @escaping (CGImage) -> Void) -> Void)?
    /// 分页画板拉到底：加一页。nil = 本机直接加。
    var addPage: (() -> Void)?
    /// 用户自己挪了视口（跟着 Mac 走的不算）。
    var onUserMove: (() -> Void)?
    private(set) var userMoved = false
    private let follower = ScrollFollower()
    private var following = false
    private var touching = false
    /// 视口中心所在的页（0 起）变了。
    var onPageChange: () -> Void = {}
    private var shownPage = -1
    /// 这次打开后还没动过视口、也没有记着的位置：内容读进来时摆成「适应内容」。
    private var fitWhenLoaded = false
    /// 分页：到底之后还在往上拉（屏幕点），一次手势只加一页。
    private var pullOver: CGFloat = 0
    private var pullFired = false
    private let pullHint = UILabel()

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
#if DEBUG
    var hasPageImage: Bool { pageSlots.images[0] != nil }
#endif

    init(session: DocSession, padID: UUID, workspace: WorkspaceManager?) {
        self.session = session
        self.padID = padID
        self.workspace = workspace
        docKey = session.displayKey.isEmpty ? "untitled" : session.displayKey
        super.init(frame: .zero)
        clipsToBounds = true
        for l in [grid, pagesLayer, pageLayer, imagesLayer, inkLayer, liveLayer, lassoLayer] as [CALayer] { layer.addSublayer(l) }
        pullHint.text = L("Keep pulling to add a page")
        pullHint.font = .preferredFont(forTextStyle: .callout)
        pullHint.isHidden = true
        addSubview(pullHint)
        installGestures()
        session.$scratchStrokes.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.strokesChanged() }.store(in: &bag)
        session.$scratchLive.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refreshLive() }.store(in: &bag)
        session.$scratchPads.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.padChanged() }.store(in: &bag)
        session.$boardImages.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.imagesChanged() }.store(in: &bag)
        session.$boardPages.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.pagesChanged() }.store(in: &bag)
        padChanged()
        strokesChanged()
        imagesChanged()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    // MARK: 状态

    var pad: ScratchPad? { session.scratchPads.first { $0.id == padID } }
    var strokes: [InkStroke] { session.strokes(pad: padID) }
    private var gridInk: UIColor { (pad?.inkIsDark ?? true) ? .black : .white }
    private var scale: CGFloat { max(1, traitCollection.displayScale) }
    private var pageRect: CGRect { pad.map { $0.pageRect(aspect: session.pageAspect($0.anchorPage)) } ?? .zero }
    private var showsPage: Bool {
        guard let p = pad, p.showPage else { return false }
        return session.remotePages.map { $0.aspects.indices.contains(p.anchorPage) } ?? (session.pdf?.page(at: p.anchorPage) != nil)
    }
    var contentBounds: CGRect? {
        var r = session.inkBounds(pad: padID)
        for x in (showsPage ? [pageRect] : []) + shownImages.map(\.rect) { r = r.map { $0.union(x) } ?? x }
        return r
    }

    private func padChanged() {
        guard let p = pad else { return }
        // 分页：纸色只铺在页上，页外是窗口底色；底纹归每页的模板管
        backgroundColor = paged ? ReaderPalette.void(night: NightMode.isOn) : p.bg.nsColor
        grid.isHidden = paged
        pagesLayer.pages = paged ? session.boardPages : []
        pagesLayer.paper = p.bg
        redraw(pagesLayer, empty: pagesLayer.isEmpty)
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
            let alive = Set(strokes.map(\.id) + images.map(\.id)).intersection(sel.ids)
            if alive.isEmpty { lassoSel = nil } else if alive.count != sel.ids.count { lassoSel = (alive, sel.bounds) }
        }
        refreshLasso()
        fitIfNeeded()
    }

    private func imagesChanged() {
        imagesLayer.sync(shownImages)
        if let fetchImage {
            for sha in Set(shownImages.map(\.image)) where !imagesLayer.hasImage(sha) {
                fetchImage(sha) { [weak self] img in self?.imagesLayer.setImage(img, sha: sha) }
            }
        } else {
            loadMissingImages(shownImages)
        }
        strokesChanged()
    }

    private func pagesChanged() {
        padChanged()
        shownPage = -1
        if didPlace { clampViewport(); viewportChanged() }
    }

    private func fitIfNeeded() {
        guard fitWhenLoaded, didPlace, contentBounds != nil else { return }
        fitWhenLoaded = false
        vp = ScratchBounds.fit(content: contentBounds, viewport: bounds.size, padding: 24)
        viewportChanged()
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
        for l in [grid, pagesLayer, imagesLayer, inkLayer, liveLayer, lassoLayer] as [CALayer] {
            l.contentsScale = scale   // 自己加的图层不会跟着屏幕倍率走，不设就是糊的
            l.frame = bounds
        }
        CATransaction.commit()
        if !didPlace {
            didPlace = true
            if didRestore {
                clampViewport()
            } else if keepsViewport, let v = Self.savedViewport(padID) {
                vp = v
                clampViewport()
            } else {
                vp = paged ? pageTop(0) : .centeredOnOrigin(viewport: now)
                fitWhenLoaded = standalone && !paged
                fitIfNeeded()
            }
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
        if keepsViewport, didPlace { Self.save(vp, for: padID) }
        pageSlots.stopWanting()
        PageHoldings.shared.remove(client: "scratchpad-\(session.id)")
        inkLayer.release()
    }

    private static let viewportsKey = "iosBoardViewports"
    /// 题目草稿纸不记（一道题一条，越攒越多），每次打开都摆成「适应内容」。
    private var keepsViewport: Bool { uplink == nil && standalone && session.board?.groupName != LibraryStore.exerciseScratchGroup }
    private static func savedViewport(_ id: UUID) -> ScratchViewport? {
        guard let a = (UserDefaults.standard.dictionary(forKey: viewportsKey)?[id.uuidString] as? [Double]), a.count == 3, a[2] > 0 else { return nil }
        return ScratchViewport(origin: CGPoint(x: a[0], y: a[1]), zoom: a[2])
    }
    private static func save(_ v: ScratchViewport, for id: UUID) {
        var d = UserDefaults.standard.dictionary(forKey: viewportsKey) ?? [:]
        d[id.uuidString] = [Double(v.origin.x), Double(v.origin.y), Double(v.zoom)]
        UserDefaults.standard.set(d, forKey: viewportsKey)
    }

    private static let edge: CGFloat = 12
    func pageTop(_ i: Int) -> ScratchViewport { session.boardLayout.pageTop(i, viewport: bounds.size, top: Self.edge, margin: Self.edge) }
    var currentPage: Int { session.boardPageIndex(forCanvasY: Double(vp.origin.y + bounds.height / (2 * vp.zoom))) }

    private func clampViewport() {
        vp = paged ? session.boardLayout.clamp(vp, viewport: bounds.size, top: Self.edge, margin: Self.edge)
            : ScratchBounds.clamp(vp, content: contentBounds, viewport: bounds.size)
    }

    private func viewportChanged() {
        grid.viewport = vp
        grid.setNeedsDisplay()
        inkLayer.update(viewport: vp, size: bounds.size, scale: scale)
        liveLayer.viewport = vp
        redraw(liveLayer, empty: liveLayer.isEmpty)
        pagesLayer.viewport = vp
        redraw(pagesLayer, empty: pagesLayer.isEmpty)
        imagesLayer.viewport = vp
        imagesLayer.relayout()
        layoutPage()
        refreshPageImage()
        refreshLasso()
        if paged, currentPage != shownPage { shownPage = currentPage; onPageChange() }
        if userMoved, !following { onUserMove?() }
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
        if showsPage, let p = pad, let remote = session.remotePages, let key = wantedPageKey(), let w = key.baseWidth {
            guard w != pageImageWidth || pageSlots.images[0] == nil else { return }
            pageSlots.want([key])
            remote.fetch(page: p.anchorPage, width: w, night: false) { [weak self] img in
                guard let self, self.pageSlots.deliver(img, key: key, page: 0, current: { [weak self] _ in self?.wantedPageKey() }) else { return }
                self.pageImageWidth = w   // Mac 出图有上限，来的可能没有要的那么宽：按要的记，免得一直重取
            }
            return
        }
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

    /// 分页：回到这一页的页顶（按页宽）；无限画布：回画布原点。
    func recenter() { animate(to: paged ? pageTop(currentPage) : .centeredOnOrigin(viewport: bounds.size)) }
    func fitContent() { animate(to: paged ? pageTop(currentPage) : ScratchBounds.fit(content: contentBounds, viewport: bounds.size)) }
    func goToPage(_ i: Int) { animate(to: pageTop(i)) }

    // MARK: 逐帧：惯性、回中过渡（没活了就停）

    private func animate(to target: ScratchViewport) {
        velocity = nil
        userMoved = true
        follower.reset()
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

    /// 摆到记着的位置。用户已经动过就不摆了。
    func restore(_ v: ScratchViewport) {
        guard !userMoved, v.zoom > 0 else { return }
        fitWhenLoaded = false
        vp = v
        didRestore = true
        guard didPlace else { return }
        clampViewport()
        viewportChanged()
    }
    private var didRestore = false

    /// 分页画板跟着 Mac 滚到这里（`BOARD-NOTE-PLAN.md §12`，只管竖向）。手指按着、惯性没停时不跟。
    func follow(page: Int, frac: Double) {
        guard paged, didPlace, !touching, velocity == nil, anim == nil else { return }
        let l = session.boardLayout
        follower.pageCount = l.count
        follower.apply(ScrollAnchor(page: page, frac: frac, seq: 0, origin: "pad"),
                       currentProgress: l.anchor(viewportY: Double(vp.origin.y), zoom: Double(vp.zoom), anchorLine: Double(Self.edge)).map { Double($0.page) + $0.frac })
        startLink()
    }

    /// 眼下滚到哪（和 Mac 同步用的口径）。
    var syncAnchor: (page: Int, frac: Double)? {
        paged ? session.boardLayout.anchor(viewportY: Double(vp.origin.y), zoom: Double(vp.zoom), anchorLine: Double(Self.edge)) : nil
    }

    func stopMotion() {
        velocity = nil
        follower.reset()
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
        if follower.isActive, let p = follower.step(now: now) {
            following = true
            vp.origin.y = CGFloat(session.boardLayout.viewportY(position: p, zoom: Double(vp.zoom), anchorLine: Double(Self.edge)))
            clampViewport()
            viewportChanged()
            following = false
        }
        if anim == nil, velocity == nil, !follower.isActive { link?.invalidate(); link = nil }
    }

    /// 内容跟着手指走 `d`（屏幕点）。
    func moveBy(_ d: CGPoint) {
        vp.origin.x -= d.x / vp.zoom
        vp.origin.y -= d.y / vp.zoom
        clampViewport()
        viewportChanged()
    }

    /// 手指拖着走。分页画板到底之后接着往上拉：拉够一段就在末尾加一页。
    func dragBy(_ d: CGPoint) {
        fitWhenLoaded = false
        userMoved = true
        let want = vp.origin.y - d.y / vp.zoom
        moveBy(d)
        guard paged else { return }
        let over = (want - vp.origin.y) * vp.zoom
        if over > 0 { pullOver += over } else if d.y > 0 { pullOver = 0 }
        if !pullFired, pullOver >= 110 {
            pullFired = true
            if let addPage { addPage() } else { session.appendBoardPages(1) }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
        pullHint.isHidden = pullFired || pullOver < 12
        let s = pullHint.intrinsicContentSize
        pullHint.frame = CGRect(x: (bounds.width - s.width) / 2, y: bounds.height - safeAreaInsets.bottom - s.height - 12, width: s.width, height: s.height)
    }

    func dragEnded() { pullOver = 0; pullFired = false; pullHint.isHidden = true }

    /// 系统剪贴板里的图（画板上「粘贴」没有笔迹时）。
    func pasteImage() {
        guard let img = UIPasteboard.general.image, let data = img.pngData() else { return }
        insertImages([(data, "")], at: vp.toCanvas(cursor ?? CGPoint(x: bounds.midX, y: bounds.midY)))
    }
    private var canPaste: Bool { uplink != nil || InkClipboard.hasInk() || (standalone && UIPasteboard.general.hasImages) }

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
        case .began: stopMotion(); touching = true
        case .changed:
            dragBy(g.translation(in: self))
            g.setTranslation(.zero, in: self)
        case .ended:
            touching = false
            dragEnded()
            let v = g.velocity(in: self)
            guard pinch.state != .changed, hypot(v.x, v.y) > 80 else { return }
            velocity = v
            startLink()
        case .cancelled, .failed: touching = false; dragEnded()
        default: break
        }
    }

    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        if g.state == .began { stopMotion() }
        guard g.state == .changed else { return }
        fitWhenLoaded = false
        userMoved = true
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
        touching = true
        fitWhenLoaded = false
        if first.isPencil { pan.isEnabled = false }   // 笔写着的时候手掌蹭到屏幕不许平移
        switch tool {
        case .lasso:
            let had = lassoSel != nil
            dragStartView = first.at
            lassoDrag = (lassoBeginMode(at: first.at), false, had)
            editMenu?.dismissMenu()
        case .erase: erase(s)
        default:
            session.scratchBegin(pad: padID, color: pen.color, width: uplink?.width(pen.width, zoom: Double(vp.zoom)) ?? pen.width, type: pen.type, points: s.map(ink))
            if let uplink, let st = session.scratchLive { uplink.began(st, pencil: first.isPencil) }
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
            let pts = s.map(ink).filter { $0.x != end.x || $0.y != end.y }
            session.scratchAppend(pts)
            uplink?.moved(pts)
        }
    }

    func endStroke(cancelled: Bool) {
        touching = false
        if !pan.isEnabled { pan.isEnabled = true }
        if let d = lassoDrag {
            lassoDrag = nil
            if cancelled { lassoPath = nil; lassoGhost = .zero; lassoScale = nil; refreshLasso(); return }
            lassoEnded(d.mode)
            if lassoSel != nil {
                if d.mode == .select || !d.moved { present(menu: "lasso", at: dragStartView) }
            } else if !d.moved, !d.had, canPaste {
                present(menu: "paste", at: dragStartView)
            }
            return
        }
        if let uplink {
            let live = session.scratchLive
            session.scratchLive = nil
            if tool == .erase { uplink.eraseEnded() } else { uplink.ended(live, cancelled: cancelled) }
            return
        }
        if cancelled { session.scratchCancel() } else { session.scratchEnd() }
        session.scratchUndo.seal()   // 一次拖动里的擦除并成一步撤销
    }

    private func erase(_ s: [Sample]) {
        if let uplink { uplink.erase(s.map(ink), page: 0); return }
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
            return UIMenu(children: [UIAction(title: L("Paste")) { [weak self] _ in
                guard let self else { return }
                if let uplink = self.uplink { uplink.paste(page: 0, at: self.vp.toCanvas(p)); return }
                self.cursor = p
                self.pasteInk()
            }])
        }
        if uplink != nil {
            return UIMenu(children: [true, false].map { cut in
                UIAction(title: cut ? L("Cut") : L("Copy")) { [weak self] _ in
                    guard let self, let ids = self.lassoSel?.ids else { return }
                    if cut { self.clearLassoSelection() }
                    self.uplink?.clip(cut: cut, page: 0, strokes: ids, notes: [])
                }
            })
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
