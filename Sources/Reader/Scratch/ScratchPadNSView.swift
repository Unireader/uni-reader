import AppKit
import Combine
import PDFKit
import UniCore
import UniStore

/// 草稿纸覆盖层（AppKit 版，替代 SwiftUI `ScratchPadOverlay`）：盖在阅读区之上的一张**无限白纸**。
///
/// 交互沿用通用无限画布那套：
///  · 拖动 = 平移；`pointerTool == .ink` 时 = 落墨 / 擦除（与阅读区本机落墨同一个开关）；
///    `.lasso` 时 = 框选移动 / 缩放纸上笔迹（与页内框选同一套规则，坐标是画布点、不夹到 0…1）
///  · 捏合 / ⌘滚轮 = 以指针为锚缩放；普通滚轮 / 双指滑 = 平移（滚轮绝不穿透到下面的 PDF）
///  · 「回中」回到画布原点；「适应内容」装下全部笔迹；右下 minimap 点 / 拖即跳
///  · 软边界 `ScratchBounds`：可视区限制在「内容包围盒 ± 1.5 屏」内，不会一路滑出去找不回来
///
/// 视口是本端私有状态（不落库不上线）；改名 / 纸样 / 页面底图开关只改 `session.scratchPads`，落库与广播由会话那边对账。
/// **画板笔记是例外**（`BoardNote.viewport`，v19）：打开时按它复位，而不是回到画布原点，离开/换视口一段时间
/// 后节流写回 `board_note`（`viewportSaveWork`）——「记住上次滚动位置」只对画板笔记做，普通草稿纸仍旧
/// 每次都回创建时的锚点（那是「从该处显示」的既有约定，两者语义不同，别混）。
@MainActor
final class ScratchPadNSView: NSView {
    let app: AppModel
    let session: DocSession
    let padID: UUID
    let docKey: String
    /// 玻璃工具栏的高度：那一条铺回阅读区底色（白纸压在玻璃工具栏底下，深色外观的白图标就看不见了）。
    var topInset: CGFloat = 0 { didSet { if oldValue != topInset { needsLayout = true } } }
    /// 画板笔记用：取图 / 存图（窗格装配时给；草稿纸用不到）。
    weak var workspace: WorkspaceManager?
    /// 题目草稿纸（`EXERCISE-PLAN.md §29`）：工具条上的名字固定显示它（如「第 3 题」），不能改名。nil = 照常。
    var fixedTitle: String? { didSet { if fixedTitle != oldValue { padChanged() } } }
    /// 题目草稿纸能「关」（盖在练习页上，关 = 收起、回到题目）：设了就有关闭键，Esc / 关闭键调它。
    var onRequestClose: (() -> Void)? { didSet { padChanged() } }

    /// 画板笔记（v16，`BOARD-NOTE-PLAN.md §3.3`）：这张纸就是一整篇画板，占一个标签页——
    /// 不能关（关 = 关标签）、没有页面底图，但能放图。
    var standalone: Bool { session.isBoard && session.board?.id == padID }
    /// 分页画板（v17，`BOARD-NOTE-PLAN.md §9`）：页竖排、竖向滚动、到底上拉加页。
    var paged: Bool { standalone && session.isPagedBoard }
    private let pagesLayer = BoardPagesCALayer()
    /// 到底之后还在往下滚（屏幕点）：超过 `pullThreshold` 就在末尾加一页；一次手势只加一页。
    var pullOver: CGFloat = 0
    private var pullFired = false
    var lastPullAt: CFTimeInterval = 0
    private static let pullThreshold: CGFloat = 110
    private let pullHint = NSTextField(labelWithString: L("Keep pulling to add a page"))

    var vp = ScratchViewport()
    private var didPlace = false
    /// 画板视口节流写回（离开/持续滚动缩放中不逐帧落库，停手 0.6s 后写一次；见 `viewportChanged`）。
    private var viewportSaveWork: DispatchWorkItem?
    /// 库里那份视口是从这里读出 / 写进去的哪一个：本端没挪过就不写（`flushViewportSave`）。平板跟着同一篇时
    /// 会把它那边的位置写进库里（`boardViewport`），Mac 这边离开时若照旧无条件写一次，就把平板的位置盖掉了。
    private var savedViewport: ScratchViewport?
    var showMinimap = true
    var cursor: CGPoint?

    private let grid = ScratchGridCALayer()
    private let pageLayer = ScratchPageCALayer()
    let imagesLayer = BoardImagesCALayer()
    /// 已落的笔迹：分块位图，平移只挪块不重画（`ScratchInkTiles.swift`）。正在写的那一笔仍在 `liveLayer` 里直接画。
    private let inkLayer = ScratchInkTilesLayer()
    /// minimap 手上的笔迹过期了（笔迹变了才重新交给它，别每帧都塞一遍全集）
    private var minimapStrokesStale = true
    /// 分页画板跟随平板滚动（`followPad`）：平滑器 + 帧驱动 + 「这一下是跟随挪的」标记 + 上次广播出去的位置
    private let follower = ScrollFollower()
    /// 帧驱动只有一个（清理方案第 78 项 / RD B18，原来跟随平板、视口过渡各起一个）：有活（跟随在走 / 过渡在走）就跑，都停了就撤。
    private var frameLink: CADisplayLink?
    private var followDriving = false
    private var lastSentAnchor: (page: Int, frac: Double)?
    private let liveLayer = ScratchInkCALayer()
    let lassoLayer = ScratchLassoCALayer()
    private let eraserRing = QuietShapeLayer()
    private let topBand = NSView()
    private let hint = NSStackView()
    private let hintTitle = NSTextField(labelWithString: L("Blank scratchpad"))
    private let hintBody = NSTextField(wrappingLabelWithString: "")
    let bar = ScratchToolbarView()
    let minimap = ScratchMinimapView()

    /// 页面底图（只有一张，在槽位里记作第 0 页；宽度按与平板 / 参考窗同一张阶梯取档，`PageImageSlots`）。
    private lazy var pageSlots: PageImageSlots = {
        let s = PageImageSlots(clientID: pageClientID, kind: .scratch, policy: .steps(PageWidthPolicy.ladder))
        s.apply = { [weak self] _, img in
            guard let self else { return }
            self.pageImageWidth = img?.width ?? 0
            self.layoutPage()
        }
        return s
    }()
    private var pageImage: CGImage? { pageSlots.images[0] }
    private var pageImageWidth = 0

    // 手势
    enum Drag { case pan(start: CGPoint, mouse: CGPoint), ink, lasso(LassoDragMode) }
    var drag: Drag?
    var dragStartView: CGPoint = .zero
    // 框选（瞬态，bounds 记画布坐标）
    var lassoPath: [CGPoint]?
    var lassoSel: (ids: Set<UUID>, bounds: CGRect)?
    var lassoGhost: CGSize = .zero
    var lassoScale: LassoScale?

    private var bag = Set<AnyCancellable>()
    var trackingArea: NSTrackingArea?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(app: AppModel, session: DocSession, padID: UUID, docKey: String) {
        self.app = app
        self.session = session
        self.padID = padID
        self.docKey = docKey
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        for l in [grid, pagesLayer, pageLayer, imagesLayer, inkLayer, liveLayer, lassoLayer] as [CALayer] { layer?.addSublayer(l) }
        registerForDraggedTypes([.fileURL, .png, .tiff])
        eraserRing.fillColor = nil
        eraserRing.lineWidth = 1.5
        layer?.addSublayer(eraserRing)
        topBand.wantsLayer = true
        hintTitle.font = .preferredFont(forTextStyle: .title3)
        hintBody.font = .preferredFont(forTextStyle: .callout)
        hintBody.alignment = .center
        hint.orientation = .vertical
        hint.spacing = 6
        hint.addArrangedSubview(hintTitle)
        hint.addArrangedSubview(hintBody)
        pullHint.font = .preferredFont(forTextStyle: .callout)
        pullHint.textColor = .labelColor
        pullHint.alignment = .center
        pullHint.isHidden = true
        for v in [hint, topBand, bar, minimap, pullHint] as [NSView] { addSubview(v) }
        buildToolbar()
        minimap.onJump = { [weak self] center in
            guard let self else { return }
            self.stopFollow()
            self.vp.origin = CGPoint(x: center.x - self.bounds.width / (2 * self.vp.zoom),
                                     y: center.y - self.bounds.height / (2 * self.vp.zoom))
            self.clampViewport()
            self.viewportChanged()
        }
        installObservers()
        refreshAll()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    // MARK: 状态

    var pad: ScratchPad? { session.scratchPads.first { $0.id == padID } }
    private var padIndex: Int { session.scratchPads.firstIndex { $0.id == padID } ?? 0 }
    var strokes: [InkStroke] { session.strokes(pad: padID) }
    /// 屏幕倍率（笔迹分块按像素切，换到倍率不同的屏幕要换一套块）
    var backingScale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }
    var isErasing: Bool { app.pointerTool == .ink && app.padMode == "erase" }
    private var eraserCanvasRadius: Double { app.eraserRadius * ScratchPad.eraserRefWidth }
    /// 这张纸是不是该认领菜单 / 键盘发来的动作：本窗口在前台，且开着的正是这张。
    private var gridInk: NSColor { (pad?.inkIsDark ?? true) ? .black : .white }
    private var voidColor: NSColor { ReaderPalette.void(night: NightMode.isOn) }

    private var pageCanvasRect: CGRect { pad.map { $0.pageRect(aspect: session.pageAspect($0.anchorPage)) } ?? .zero }
    private var showsPage: Bool {
        guard let p = pad else { return false }
        return p.showPage && session.pdf?.page(at: p.anchorPage) != nil
    }
    /// 画板上的图（草稿纸上恒为空）。
    var images: [BoardImage] { standalone ? session.boardImages : [] }
    private var contentBounds: CGRect? {
        // 笔迹外框走会话里按修订号缓存的那份（视口每变一次都来，别每次逐点重算）
        var r = session.inkBounds(pad: padID)
        if showsPage { r = r.map { $0.union(pageCanvasRect) } ?? pageCanvasRect }
        for im in images { r = r.map { $0.union(im.rect) } ?? im.rect }
        if paged, let pb = session.boardLayout.bounds { r = r.map { $0.union(pb) } ?? pb }
        return r
    }
    var hasContent: Bool { !strokes.isEmpty || showsPage || !images.isEmpty || paged }

    private func installObservers() {
        session.$scratchStrokes.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.strokesChanged() }.store(in: &bag)
        session.$scratchLive.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshLive() }.store(in: &bag)
        session.$scratchPads.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.padChanged() }.store(in: &bag)
        session.$boardImages.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.imagesChanged() }.store(in: &bag)
        session.$boardPages.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.pagesChanged() }.store(in: &bag)
        session.boardScrollFromPad.receive(on: DispatchQueue.main)
            .sink { [weak self] a in self?.followPad(page: a.page, frac: a.frac, t: a.t) }.store(in: &bag)
        app.$pointerTool.receive(on: DispatchQueue.main)
            .sink { [weak self] t in
                guard let self else { return }
                if t != .lasso { self.clearLassoSelection() }   // 切走框选工具即放弃选中
                self.refreshHint()
                self.window?.invalidateCursorRects(for: self)
                self.refreshEraserRing()
            }.store(in: &bag)
        app.$padMode.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshEraserRing() }.store(in: &bag)
        NightMode.changes.sink { [weak self] in self?.topBand.layer?.backgroundColor = self?.voidColor.cgColor }
            .store(in: &bag)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            if standalone { session.boardView = self }   // 有视图了：平板滚动由这里跟随、写库
        } else {
            // 换视图时新的先挂上、旧的随后摘（不再淡出），只摘自己挂的那个
            if session.boardView === self { session.boardView = nil }
            // 关纸 / 切纸后这张页图不再需要：撤掉本端的 wanted 声明
            pageSlots.stopWanting()
            PageHoldings.shared.remove(client: pageClientID)
            flushViewportSave()   // 画板笔记：离开前把节流中的视口立即写一次，别等 0.6s
            inkLayer.release()    // 还没开始画的笔迹块作废
            stopFollow()
        }
    }

    /// 挪到倍率不同的屏幕：笔迹块按新倍率重出（`update` 发现块缩放对不上会自己换）
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if didPlace { viewportChanged() }
    }

    // MARK: 刷新

    private func refreshAll() {
        pagesLayer.pages = paged ? session.boardPages : []
        padChanged()
        strokesChanged()
        imagesChanged()
        refreshLive()
        topBand.layer?.backgroundColor = voidColor.cgColor
    }

    private func padChanged() {
        guard let p = pad else { return }
        // 分页：纸色只铺在页上，页外是窗口底色；底纹归每页的模板管，画布底纹不画
        layer?.backgroundColor = (paged ? voidColor : p.bg.nsColor).cgColor
        grid.isHidden = paged
        grid.pattern = p.pattern
        grid.ink = gridInk
        grid.setNeedsDisplay()
        pagesLayer.paper = p.bg
        pagesLayer.setNeedsDisplay()
        bar.setStandalone(standalone)
        bar.setClosable(!standalone || onRequestClose != nil)
        bar.setPaged(paged)
        // 画板：名字的真源此刻就是这张纸（`session.board` 要等下一拍落库时才跟上）
        bar.setRenamable(fixedTitle == nil)
        bar.update(title: fixedTitle ?? (standalone ? (p.title.isEmpty ? L("Untitled Board") : p.title) : p.displayName(index: padIndex)),
                   showPage: p.showPage,
                   pageEnabled: session.pdf?.page(at: p.anchorPage) != nil, anchorPage: p.anchorPage,
                   showMinimap: showMinimap, hasContent: hasContent, zoom: vp.zoom)
        refreshPageImage()
        layoutPage()
        refreshHint()
        refreshMinimap()
    }

    private func strokesChanged() {
        inkLayer.setStrokes(strokes)
        if didPlace { inkLayer.update(viewport: vp, size: bounds.size, scale: backingScale) }
        minimapStrokesStale = true
        pruneSelection()
        refreshLasso()
        refreshHint()
        refreshMinimap()
        bar.setHasContent(hasContent)
    }

    /// 选中项可能已被擦除 / 撤销 / 删掉：只留还活着的（笔迹与图片的 id 放在同一个集合里）。
    private func pruneSelection() {
        if let sel = lassoSel {
            let alive = Set(strokes.map(\.id) + images.map(\.id)).intersection(sel.ids)
            if alive.isEmpty { lassoSel = nil } else if alive.count != sel.ids.count { lassoSel = (alive, sel.bounds) }
        }
    }

    /// 画板上的图变了（加 / 挪 / 缩放 / 删 / 撤销）：子图层重排，缺像素的去后台解码。
    private func imagesChanged() {
        let list = images
        imagesLayer.sync(list)
        loadMissingImages(list)
        pruneSelection()
        refreshLasso()
        refreshHint()
        refreshMinimap()
        bar.setHasContent(hasContent)
    }

    /// 分页画板的页变了（加页 / 插页 / 删页 / 改背景 / 改尺寸）：页面层重画，视口夹回页范围内。
    private func pagesChanged() {
        pagesLayer.pages = paged ? session.boardPages : []
        redraw(pagesLayer, empty: pagesLayer.isEmpty)
        padChanged()
        if paged, didPlace { clampViewport(); viewportChanged() }
    }

    private func refreshLive() {
        if let live = session.scratchLive, live.padId == padID { liveLayer.strokes = [live] } else { liveLayer.strokes = [] }
        redraw(liveLayer, empty: liveLayer.isEmpty)
        refreshHint()
    }

    /// 空白纸的引导（有笔迹 / 垫着页面 / 正在写时不出）。
    private func refreshHint() {
        let show = !paged && strokes.isEmpty && images.isEmpty && !showsPage && session.scratchLive == nil
        hint.isHidden = !show
        guard show else { return }
        hintTitle.stringValue = standalone && fixedTitle == nil ? L("Blank board") : L("Blank scratchpad")
        hintBody.stringValue = app.pointerTool == .ink
            ? L("Draw anywhere. Drag with the hand tool to pan, pinch to zoom.")
            : L("Pick the pen in the pen rack to write. Drag to pan, pinch to zoom.")
        let c = gridInk.withAlphaComponent(0.28)
        hintTitle.textColor = c
        hintBody.textColor = c
    }

    private func refreshMinimap() {
        let show = showMinimap && hasContent && !paged   // 分页有页码，不要 minimap
        minimap.isHidden = !show
        guard show else { return }
        if minimapStrokesStale {
            minimap.strokes = strokes
            minimapStrokesStale = false
        }
        minimap.viewport = vp
        minimap.viewSize = bounds.size
        minimap.pageRect = showsPage ? pageCanvasRect : nil
        minimap.imageRects = images.map(\.rect)
    }

    func refreshEraserRing() {
        guard isErasing, app.eraserRing, let c = cursor else { eraserRing.isHidden = true; return }
        let r = eraserCanvasRadius * vp.zoom
        eraserRing.isHidden = false
        eraserRing.strokeColor = NSColor.controlAccentColor.cgColor
        eraserRing.path = CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2), transform: nil)
    }

    /// 视口一变：底纹 / 笔迹 / 页面 / 框选 / 圆环 / minimap / 缩放读数都跟上。
    func viewportChanged() {
        grid.viewport = vp
        grid.setNeedsDisplay()
        inkLayer.update(viewport: vp, size: bounds.size, scale: backingScale)
        liveLayer.viewport = vp
        redraw(liveLayer, empty: liveLayer.isEmpty)
        imagesLayer.viewport = vp
        imagesLayer.relayout()
        pagesLayer.viewport = vp
        redraw(pagesLayer, empty: pagesLayer.isEmpty)
        layoutPage()
        refreshPageImage()
        refreshLasso()
        refreshEraserRing()
        refreshMinimap()
        bar.setZoom(vp.zoom)
        if paged { bar.setPageLabel(currentPageIndex + 1, of: session.boardPages.count) }
        if standalone { scheduleViewportSave() }
        if paged, standalone { reportBoardScroll() }
    }

    /// 画板视口写回，节流到停手 0.6s 后一次（滚动/缩放中每帧都调 `viewportChanged`，不能逐帧落库）。
    private func scheduleViewportSave() {
        viewportSaveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.flushViewportSave() }
        viewportSaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }
    private func flushViewportSave() {
        viewportSaveWork?.cancel(); viewportSaveWork = nil
        guard standalone, didPlace, vp != savedViewport else { return }
        workspace?.saveBoardViewport(id: padID, origin: vp.origin, zoom: vp.zoom)
        savedViewport = vp
    }

    /// 视口中心所在的页（0 起）。
    var currentPageIndex: Int {
        session.boardPageIndex(forCanvasY: Double(vp.origin.y + bounds.height / (2 * vp.zoom)))
    }

    // MARK: 布局

    override func layout() {
        super.layout()
        let b = bounds
        let old = grid.frame.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [grid, pagesLayer, imagesLayer, inkLayer, liveLayer, lassoLayer, eraserRing] as [CALayer] { l.frame = b }
        CATransaction.commit()
        let ps = pullHint.fittingSize
        pullHint.frame = NSRect(x: (b.width - ps.width) / 2, y: b.height - 40, width: ps.width, height: ps.height)
        topBand.frame = NSRect(x: 0, y: 0, width: b.width, height: topInset)
        topBand.isHidden = topInset <= 0
        let bs = bar.fittingSize
        bar.frame = NSRect(x: (b.width - bs.width) / 2, y: topInset + 10, width: bs.width, height: bs.height)
        minimap.frame = NSRect(x: b.width - 14 - 176, y: b.height - 14 - 124, width: 176, height: 124)
        let hs = hint.fittingSize
        hint.frame = NSRect(x: (b.width - min(hs.width, b.width - 40)) / 2, y: (b.height - hs.height) / 2,
                            width: min(hs.width, b.width - 40), height: hs.height)
        if !didPlace, b.width > 1, b.height > 1 {
            // 打开 = 回到画布原点（「从该处显示」）；分页 = 按页宽适配、停在第一页顶。
            // 画板笔记例外：存过视口（`viewport.zoom > 0`）就回到离开那一刻，不回原点/页顶。
            // 现读库：`session.board` 是装载时的快照，之后本机切走再切回、平板回传的位置都只在库里。
            didPlace = true
            pagesLayer.pages = paged ? session.boardPages : []
            let saved = standalone ? (workspace?.board(id: padID)?.viewport ?? session.board?.viewport) : nil
            if let saved, saved.zoom > 0 {
                savedViewport = saved
                vp = saved
                clampViewport()
            } else {
                vp = paged ? pageTop(0) : .centeredOnOrigin(viewport: b.size)
            }
            // 分页画板：会话上记着的同步位置比库里新（标签没激活时平板滚过——那时没有视图接——或刚才在这一篇的
            // 上一个视图里滚过），竖向按它摆；缩放与横向仍用上面那份
            if paged, standalone, let a = session.boardScrollAnchor {
                vp.origin.y = CGFloat((Double(a.page) + a.frac) * session.boardLayout.stride) - anchorLine / vp.zoom
                clampViewport()
            }
        } else if didPlace, old.width > 1, old.height > 1, old != b.size {
            // 窗口缩放：保持画布中心不动
            vp.origin.x += (old.width - b.width) / (2 * vp.zoom)
            vp.origin.y += (old.height - b.height) / (2 * vp.zoom)
            clampViewport()
        }
        viewportChanged()
    }

    private func layoutPage() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard showsPage else { pageLayer.isHidden = true; return }
        let r = pageCanvasRect, o = vp.origin, z = vp.zoom
        pageLayer.isHidden = false
        pageLayer.set(image: pageImage,
                      frame: CGRect(x: (r.minX - o.x) * z, y: (r.minY - o.y) * z, width: r.width * z, height: r.height * z),
                      ink: gridInk)
    }

    func clampViewport() { vp = clamped(vp) }

    /// 视口夹取：无限画布走软边界（`ScratchBounds`）；分页夹在页范围内——页比视口窄时水平居中，
    /// 竖向上下各留一段边距（顶上多让出工具栏那段）。
    func clamped(_ v: ScratchViewport) -> ScratchViewport {
        guard paged, let pb = session.boardLayout.bounds else {
            return ScratchBounds.clamp(v, content: contentBounds, viewport: bounds.size)
        }
        var out = v
        let z = max(v.zoom, 0.0001), visW = bounds.width / z, visH = bounds.height / z
        let margin = 24 / z, top = (topInset + 56) / z
        if pb.width + 2 * margin <= visW {
            out.origin.x = pb.midX - visW / 2
        } else {
            out.origin.x = min(max(v.origin.x, pb.minX - margin), pb.maxX + margin - visW)
        }
        let minY = pb.minY - top, maxY = max(minY, pb.maxY + margin * 2 - visH)
        out.origin.y = min(max(v.origin.y, minY), maxY)
        return out
    }

    /// 分页：第 i 页页顶、按页宽适配（缩放上限 2，页再窄也不放太大）。
    func pageTop(_ i: Int) -> ScratchViewport {
        let l = session.boardLayout, s = bounds.size
        let z = min(max((s.width - 48) / CGFloat(l.width), ScratchViewport.zoomMin), 2)
        let r = l.rect(min(max(0, i), max(0, l.count - 1)))
        let v = ScratchViewport(origin: CGPoint(x: r.midX - s.width / (2 * z), y: r.minY - anchorLine / z), zoom: z)
        return clamped(v)
    }

    /// 「页顶该摆的那条线」离视图顶的距离（屏幕点）：停在某页页顶时那一页的页顶就在这里。
    /// 也是与平板同步滚动的锚点（安卓 `ScratchCanvas.PAGED_TOP` 同为 56，`PROTOCOL.md` boardScroll）。
    private var anchorLine: CGFloat { topInset + 56 }

    // MARK: 与平板同步滚动（分页画板，`BOARD-NOTE-PLAN.md §12`）

    /// 平板滚 → 这里平滑跟过去（同 PDF 阅读区那套 `ScrollFollower`：只跟随、不外推，带平板时间戳插值）
    private func followPad(page: Int, frac: Double, t: Double) {
        guard paged, standalone, didPlace else { return }
        follower.pageCount = session.boardPages.count
        follower.apply(ScrollAnchor(page: page, frac: frac, seq: 0, origin: "pad", senderT: t))
        needFrames()
    }

    /// 要逐帧走了：帧驱动没起就起一个。
    private func needFrames() {
        guard frameLink == nil else { return }
        let link = displayLink(target: self, selector: #selector(frameTick))
        link.add(to: .main, forMode: .common)
        frameLink = link
    }

    /// 每帧：视口过渡走一步、跟随平板走一步；两样都没活了就撤掉帧驱动。
    @objc private func frameTick() {
        if viewportAnim != nil { animStep() }
        if follower.isActive, let p = follower.step(now: CACurrentMediaTime()), paged {
            vp.origin.y = CGFloat(session.boardLayout.viewportY(position: p, zoom: Double(vp.zoom), anchorLine: Double(anchorLine)))
            clampViewport()
            followDriving = true
            viewportChanged()
            followDriving = false
        }
        if viewportAnim == nil && !follower.isActive { frameLink?.invalidate(); frameLink = nil }
    }

    /// 本机动了视口（滚轮 / 捏合 / 拖动 / 点击 / 回中 / minimap）：不再跟平板，此后本机领头。
    func stopFollow() {
        guard follower.isActive || follower.isSuppressing else { return }
        follower.reset()   // 帧驱动下一帧看到没活了自己撤
    }

    /// 记下此刻的同步位置；是本机自己动的（不是在跟平板）就广播给平板。
    /// 位置 = 锚线落在画布的 y，折成「第几页 + 在这一页（页高 + 页缝）里的比例」，页与页之间连续。
    private func reportBoardScroll() {
        guard didPlace, let a = session.boardLayout.anchor(viewportY: Double(vp.origin.y), zoom: Double(vp.zoom),
                                                           anchorLine: Double(anchorLine)) else { return }
        session.boardScrollAnchor = a
        app.boardAnchorLine = anchorLine   // 标签没激活时 AppModel 换算平板位置要用
        app.boardAnchorMoved(session)      // 滚出平板那份笔迹的几页了就换一份
        let same = lastSentAnchor.map { $0.page == a.page && abs($0.frac - a.frac) < 1e-5 } ?? false
        // 跟随平板时（及收敛后那 0.1s）不回发；这时的位置平板本来就知道，记成「已发」，免得之后原样回声一次
        if followDriving || follower.isSuppressing { lastSentAnchor = a; return }
        guard !same else { return }
        lastSentAnchor = a
        app.broadcastBoardScroll(session)
    }

    /// 分页到底后继续往下滚 / 拖：累计超出的屏幕距离；超过阈值就在末尾加一页（一次手势只加一页）。
    /// `over` = 这一下想走但被夹掉的距离（屏幕点，正 = 往下）。
    func notePull(_ over: CGFloat, ended: Bool) {
        guard paged else { return }
        if over > 0 { pullOver += over } else if over < 0 { pullOver = 0 }
        pullHint.isHidden = !(pullOver > 12 && !pullFired)
        if !pullFired, pullOver >= Self.pullThreshold {
            pullFired = true
            pullHint.isHidden = true
            session.appendBoardPages(1)
        }
        if ended { pullOver = 0; pullFired = false; pullHint.isHidden = true }
    }

    // MARK: 页面底图（走阅读区同一个渲染引擎；一律不反色；像素宽按缩放折进几档，跨档才重渲）

    private var pageClientID: String { "scratchpad-\(session.id)" }

    /// 眼下要的那张底图的键（纸不开着 / 不显示页面 = nil）。
    private func wantedPageKey() -> RenderKey? {
        guard let p = pad, p.showPage else { return nil }
        let scale = Double(window?.backingScaleFactor ?? 2)
        let w = pageSlots.width(for: ScratchPad.pageRefWidth * Double(vp.zoom) * scale)
        return PageRenderEngine.baseKey(doc: docKey, page: p.anchorPage, pixelWidth: w, night: false)
    }

    private func refreshPageImage() {
        guard let p = pad, p.showPage, let pdf = session.pdf, p.anchorPage < pdf.pageCount, let key = wantedPageKey(),
              let w = key.baseWidth else {
            pageSlots.removeAll()
            pageImageWidth = 0
            return
        }
        guard w != pageImageWidth || pageImage == nil else { return }
        pageSlots.want([key])
        // 迟到守门（`PageSlotRule`）：纸关了 / 不显示页面了不写；不是眼下那一版的只在还没有底图时先顶上
        pageSlots.request(.init(key: key, doc: pdf, index: p.anchorPage, pixelWidth: w, night: false,
                                align: session.pageAlign(p.anchorPage)), page: 0,
                          current: { [weak self] _ in
                              guard let self, self.session.openPadID == self.padID else { return nil }
                              return self.wantedPageKey()
                          }, written: { [weak self] in self?.reportPageHolding() })
        reportPageHolding()
    }

    private func reportPageHolding() {
        pageSlots.report(label: pad?.title ?? "", active: window != nil, realized: nil)
    }

    // MARK: 工具条

    private func buildToolbar() {
        bar.onRename = { [weak self] t in self?.commitRename(t) }
        bar.onRecenter = { [weak self] in
            guard let self else { return }
            // 分页：回到当前页页顶（按页宽）；无限画布：回画布原点
            self.animateViewport(to: self.paged ? self.pageTop(self.currentPageIndex)
                                                : .centeredOnOrigin(viewport: self.bounds.size))
        }
        bar.onFit = { [weak self] in
            guard let self else { return }
            if self.paged {   // 分页：适配页宽，停在当前页
                self.animateViewport(to: self.pageTop(self.currentPageIndex))
                return
            }
            self.animateViewport(to: ScratchBounds.fit(content: self.contentBounds, viewport: self.bounds.size))
        }
        bar.onPages = { [weak self] anchor in self?.showPagesPanel(from: anchor) }
        bar.onToggleMinimap = { [weak self] in
            guard let self else { return }
            self.showMinimap.toggle()
            self.padChanged()
        }
        bar.onTogglePage = { [weak self] in self?.togglePage() }
        bar.onPaper = { [weak self] anchor in self?.showPaperPicker(from: anchor) }
        bar.onClose = { [weak self] in self?.close() }
        bar.onInsertImage = { [weak self] in self?.chooseImageFile() }
    }

    private var viewportAnim: (from: ScratchViewport, to: ScratchViewport, start: CFTimeInterval)?

    /// 回中 / 适应内容：0.18s 缓出过渡（逐帧改视口，整层重画）。
    func animateViewport(to target: ScratchViewport) {
        stopFollow()
        viewportAnim = (vp, target, CACurrentMediaTime())
        needFrames()
    }

    /// 过渡走一步（`frameTick` 调）。
    private func animStep() {
        guard let a = viewportAnim else { return }
        let t = min(1, (CACurrentMediaTime() - a.start) / 0.18)
        let e = 1 - pow(1 - t, 3)
        vp = ScratchViewport(origin: CGPoint(x: a.from.origin.x + (a.to.origin.x - a.from.origin.x) * e,
                                             y: a.from.origin.y + (a.to.origin.y - a.from.origin.y) * e),
                             zoom: a.from.zoom + (a.to.zoom - a.from.zoom) * e)
        viewportChanged()
        if t >= 1 { viewportAnim = nil }
    }

    private func togglePage() {
        guard let i = session.scratchPads.firstIndex(where: { $0.id == padID }) else { return }
        session.scratchPads[i].showPage.toggle()
        session.scratchPads[i].updatedAt = .now
        pageImageWidth = 0
        clampViewport()
        viewportChanged()
    }

    private func commitRename(_ title: String) {
        guard let i = session.scratchPads.firstIndex(where: { $0.id == padID }) else { return }
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t != session.scratchPads[i].title else { return }
        session.scratchPads[i].title = t
        session.scratchPads[i].updatedAt = .now
    }

    /// 改纸样（底纹与底色各自可单独改；不变则不写，免得白白触发一次对账 + 广播）。
    private func setPaper(bg: InkColor? = nil, pattern: ScratchPattern? = nil) {
        guard let i = session.scratchPads.firstIndex(where: { $0.id == padID }) else { return }
        var p = session.scratchPads[i]
        if let bg { p.bg = bg }
        if let pattern { p.pattern = pattern }
        guard p.bg != session.scratchPads[i].bg || p.pattern != session.scratchPads[i].pattern else { return }
        p.updatedAt = .now
        session.scratchPads[i] = p
    }

    private var paperPopover: NSPopover?
    /// 纸样弹出框跟着纸样变的订阅：属于这一个弹出框，再开一个就换掉（原来存进 `bag`，每开一次多挂一个，P0-27）。
    private var paperPopoverSub: AnyCancellable?

    /// 纸样选择器：底纹（无 / 点阵 / 小格）× 底色（一组预设纸色）。
    /// 分页画板：只给纸色（底纹分页时不画；每页背景在「页面」面板）。
    private func showPaperPicker(from anchor: NSView) {
        guard let p = pad else { return }
        let root = PaperPickerView(bg: p.bg, pattern: p.pattern, showsPattern: !paged)
        root.onPattern = { [weak self] pat in self?.setPaper(pattern: pat) }
        root.onColor = { [weak self] c in self?.setPaper(bg: c) }
        let vc = NSViewController()
        vc.view = root
        let pop = NSPopover()
        pop.contentViewController = vc
        pop.behavior = .transient
        pop.contentSize = root.frame.size
        paperPopover = pop
        pop.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
        paperPopoverSub = session.$scratchPads.receive(on: DispatchQueue.main)
            .sink { [weak self, weak root] _ in
                guard let root, let p = self?.pad else { return }
                root.update(bg: p.bg, pattern: p.pattern)
            }
    }

    func close() {
        if let c = onRequestClose { app.scratchInkCancel(in: session); c(); return }
        guard !standalone else { return }
        app.scratchInkCancel(in: session)
        session.openPadID = nil
    }
}


#if DEBUG
// MARK: - 自测用的访问口（`Sources/SelfTest/`，只在 Debug 包里有）
extension ScratchPadNSView {
    /// 平移视口（同滚动时的那条路：改视口 → `viewportChanged`）。
    func selfTestPan(dx: CGFloat, dy: CGFloat) {
        vp = ScratchViewport(origin: CGPoint(x: vp.origin.x + dx, y: vp.origin.y + dy), zoom: vp.zoom)
        viewportChanged()
    }

    /// 还在跟随平板滚动吗（平滑跟随的动画还在走）。
    var selfTestFollowingPad: Bool { follower.isActive }
    /// 页面底图此刻的像素宽（没有 = 0）与有没有图。
    var selfTestPageImageWidth: Int { pageImage?.width ?? 0 }
    /// 缩放视口（同捏合走的那条路），以视图中心为锚点。
    func selfTestZoom(by factor: CGFloat) {
        vp = clamped(vp.zoomed(by: factor, anchorScreen: CGPoint(x: bounds.midX, y: bounds.midY)))
        viewportChanged()
    }
    /// 帧驱动在不在跑（只有一个）。
    var selfTestFrameDriverRunning: Bool { frameLink != nil }
    /// 回中 / 适应内容那种视口过渡（同工具条按钮走的那条路）。
    func selfTestAnimateToPage(_ i: Int) { animateViewport(to: pageTop(i)) }
}
#endif

