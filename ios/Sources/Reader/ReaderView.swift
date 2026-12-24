import Combine
import PDFKit
import QuartzCore
import UIKit
import UniCore

/// iOS 版阅读区：`UIScrollView` → `docView` → 每页一组 `PageLayerGroup`。
///
/// 和 Mac 版 `ReaderView`（`Sources/Reader/ReaderView.swift`）同名、同成员：布局来源、哪些页建图层、笔迹层、出图调度、
/// 标记层、选字编的是同一批文件（`ReaderView+Pages / +Render / +Marks / +TextSelect`）。这里只有平台自己的部分：
/// 滚动视图、缩放、落位、锚点，手势在 `+Touch`，图钉在 `+Pins`。
///
/// 坐标约定同 Mac：文档坐标里页宽恒为 `fitBasis`；缩放 = `scrollView.zoomScale`；屏幕页宽 = `fitBasis × zoom`。
/// `contentOffset` 是屏幕点，换成文档坐标要 ÷ zoom。
/// 🔴 图层一律无隐式动画（`QuietLayer`），图只替换不清空，缩放只用滚动视图自带的（红线 ①）。
@MainActor
final class ReaderView: UIView, UIScrollViewDelegate, InkSurface {
    let session: DocSession
    let app: AppModel
    /// 输入板上没有工作区（书在 Mac 上）。
    let workspace: WorkspaceManager?
    let docKey: String

    let scrollView = UIScrollView()
    let docView = UIView()
    /// 图钉、框选、选字手柄等固定屏幕尺寸的东西，盖在滚动视图上、不挡页面的手势。
    let overlay = ReaderOverlayView()

    // MARK: 布局 / 缩放

    var pageLayout: PageLayout?
    var fitBasis: CGFloat = 0
    var userZoomed = false
    var canvasMarginState: Double = CanvasMargin.step
    let zoomMin: CGFloat = 1
    let zoomMax: CGFloat = 8
    /// 整页基图最宽多少像素，再清楚靠贴片。手机内存紧，比 Mac（2800）低一档。
    let basePixelCap = 2200

    // MARK: 实化 / 页图（含义同 Mac 版同名成员）

    var realized: ClosedRange<Int> = 0...0
    var didRealize = false
    var groups: [Int: PageLayerGroup] = [:]
    var pool: [PageLayerGroup] = []
    lazy var slots: PageImageSlots = {
        let s = PageImageSlots(clientID: clientID, kind: .reader,
                               policy: session.remotePages == nil ? .exact(min: 200, cap: basePixelCap) : .steps(PageWidthPolicy.ladder))
        s.apply = { [weak self] page, img in
            guard let self else { return }
            if img != nil { self.staleImages.remove(page) }
            self.groups[page]?.image.contents = img
        }
        return s
    }()
    var images: [Int: CGImage] { slots.images }
    var tiles: [Int: PageTile] = [:]
    var basePixelW = 0
    var recentBaseWidths: [Int] = []
    var keepRange: ClosedRange<Int> = 0...Int.max
    let clientID = UUID().uuidString
    var nightLive = NightMode.isOn
    var imagesNight = NightMode.isOn
    var nightFlipping = false
    var nightFlipPending = false
    var enhanceLive: ScanEnhanceParams?
    var staleImages = Set<Int>()
    var staleTiles = Set<Int>()
    var enhanceSig: String? { enhanceLive?.signature }
    static let thumbnailPixelWidth = 240

    // MARK: 滚动 / 锚点

    let follower = ScrollFollower()
    var interpEnabled = true
    var lastAppliedSeq = 0
    var lastEmitAt: CFTimeInterval = 0
    var lastEmitted: (page: Int, frac: Double)?
    var matchPulsePending = false
    var matchPulseT: CGFloat = 1
    var matchPulseStart: CFTimeInterval = 0
    /// 「重排 + 钉回」途中：滚动视图同步报上来的位置不作数（同 Mac，否则错误页码会存进阅读进度）。
    var relayouting = false
    var frameLink: CADisplayLink?

    // MARK: 交互

    var selection: TextSelection? { didSet { selectionChanged(from: oldValue); updateSelectionHandles() } }
    var boxSelectPages: [Int: [BoxSelectItem]] = [:]
    var boxSelectStrokeBase: [Int: [BoxSelectItem]] = [:]
    nonisolated static let defaultTool: ReaderTool = .read
    /// 眼下的工具（看 / 写 / 擦 / 框选）。
    var tool: ReaderTool = .read { didSet { toolChanged(); if oldValue != tool { onToolChange() } } }
    var onToolChange: () -> Void = {}
    /// 写字用的笔。
    var pen: PenPreset = PenPresets.load().first ?? PenPresets.defaults[0]
    /// 手指也能写 / 擦（没有 Apple Pencil 的设备）；关着时手指只管滚动和缩放。
    var fingerDraws = false { didSet { toolChanged() } }
    /// 写的归别处管（输入板）。nil = 本机的书。
    weak var uplink: InkUplink?
    let inkGesture = InkGestureRecognizer()
    /// 长按选中的那个词（拖着扩大选区时，整个词始终留在选区里）；松手后为 nil。
    var selectedWord: (page: Int, rect: CGRect)? { didSet { updateSelectionHandles() } }
    var handleDrag: HandleDrag?

    // 框选（成员含义同 Mac 版同名成员，逻辑在共用的 `ReaderView+Lasso`）
    var lassoSelection: LassoSelection? { didSet { updateLassoOverlay() } }
    var lassoPath: [CGPoint]?
    var lassoGhostOffset: CGSize = .zero
    var lassoGhostScale: LassoScale?
    /// 这一次框选手势：干什么、从哪起手（屏幕点）、动过没有、起手前有没有选中的。
    var lassoDrag: (mode: LassoDragMode, start: CGPoint, moved: Bool, hadSelection: Bool)?
    /// 粘贴落在哪（弹菜单那一处，文档坐标）。
    var cursorDoc: CGPoint?
    var editMenu: UIEditMenuInteraction?
    var pins: [UUID: PinButton] = [:]
    var onTap: () -> Void = {}
    /// 首次落位好了。
    var onSetup: () -> Void = {}
    var onOpenNote: (UUID, UIView) -> Void = { _, _ in }
    var onOpenImage: (UUID, UIView) -> Void = { _, _ in }
    var onAddNote: (PendingNote) -> Void = { _ in }
    var onOpenPad: (UUID) -> Void = { _ in }
    var onNewPad: (_ page: Int, _ nx: Double, _ ny: Double) -> Void = { _, _, _ in }
    var onOpenReview: (UUID, UIView) -> Void = { _, _ in }
    var onAddReview: (_ page: Int, _ frac: Double) -> Void = { _, _ in }
    var onAddTOCEntry: (_ page: Int, _ frac: Double) -> Void = { _, _ in }

    // MARK: 生命周期

    var didSetup = false
    var tornDown = false
    var isActiveWindow = true
    var lastFitAvail: CGFloat = 0
    var appearAt: CFTimeInterval = 0
    var settleWork: DispatchWorkItem?
    var bag = Set<AnyCancellable>()

    init(session: DocSession, app: AppModel, workspace: WorkspaceManager?) {
        self.session = session
        self.app = app
        self.workspace = workspace
        docKey = session.displayKey.isEmpty ? "untitled" : session.displayKey
        super.init(frame: .zero)
        enhanceLive = ScanEnhance.params(for: session.contentHash)
        backgroundColor = voidColor

        scrollView.delegate = self
        scrollView.minimumZoomScale = zoomMin
        scrollView.maximumZoomScale = zoomMax
        scrollView.backgroundColor = voidColor
        scrollView.contentInsetAdjustmentBehavior = .always
        scrollView.alwaysBounceVertical = true
        scrollView.delaysContentTouches = false
        docView.layer.masksToBounds = false
        scrollView.addSubview(docView)
        for v in [scrollView, overlay] {
            v.frame = bounds
            v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(v)
        }
        overlay.selectionHandles.onDrag = { [weak self] in self?.handleDragged($0, start: $1, at: $2) }
        follower.onSettled = { [weak self] in if let self, !self.tornDown { self.updateRealized() } }
        installObservers()
        installGestures()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    // MARK: 共用代码要的平台成员

    var visibleDocRect: CGRect {
        let z = max(0.0001, zoom), o = scrollView.contentOffset
        return CGRect(x: (o.x - docView.frame.minX) / z, y: (o.y - docView.frame.minY) / z,
                      width: scrollView.bounds.width / z, height: scrollView.bounds.height / z)
    }
    var pageHostLayer: CALayer? { docView.layer }
    func setDocumentSize(_ size: CGSize) {
        // 🔴 缩放过的视图不能直接改 frame（它带着变换）：改 bounds，再按变换后的大小摆 center 和 contentSize
        guard docView.bounds.size != size else { return }
        let z = zoom
        docView.bounds = CGRect(origin: .zero, size: size)
        docView.center = CGPoint(x: size.width * z / 2, y: size.height * z / 2)
        scrollView.contentSize = CGSize(width: size.width * z, height: size.height * z)
    }
    var backingScale: CGFloat { max(1, traitCollection.displayScale) }
    var isZooming: Bool { scrollView.isZooming || scrollView.isZoomBouncing || zoomAnimating }
    var zoomAnimating = false
    var appearanceKey: String { "\(traitCollection.userInterfaceStyle.rawValue)" }
    func resolved(_ c: UIColor) -> CGColor { c.resolvedColor(with: traitCollection).cgColor }

    var paperColor: CGColor { ReaderPalette.paper(night: nightLive) }
    var voidColor: UIColor { ReaderPalette.void(night: nightLive) }

    func undoStep(redo: Bool) { if let uplink { uplink.undo(redo: redo) } else { performUndo(redo: redo) } }

    // MARK: 几何换算

    var zoom: CGFloat { scrollView.zoomScale }
    var ds: CGFloat { fitBasis / PageLayout.refWidth }
    var canvasMargin: Double { session.canvasMode ? canvasMarginState : 0 }
    var inkXRange: ClosedRange<Double> { CanvasMargin.xRange(margin: canvasMargin) }
    var marginDoc: CGFloat { fitBasis * CGFloat(canvasMargin) }
    var pageW: CGFloat { fitBasis * zoom }
    var insetTopDoc: CGFloat { scrollView.adjustedContentInset.top / max(0.0001, zoom) }
    var topDocY: CGFloat { (visibleDocRect.minY + insetTopDoc) / max(0.0001, ds) }
    var fitAvail: CGFloat {
        max(1, bounds.width - safeAreaInsets.left - safeAreaInsets.right)
    }

    func pageFrame(_ i: Int) -> CGRect {
        guard let layout = pageLayout else { return .zero }
        return CGRect(x: marginDoc, y: layout.offsets[i] * ds, width: fitBasis, height: layout.heights[i] * ds)
    }

    // MARK: 布局

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !tornDown else { return }
        guard didSetup else { setupIfPossible(); return }
        if abs(fitAvail - lastFitAvail) > 0.5 { refit() }
        layoutOverlay()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    /// 首次落位：基准 / 缩放 / 位置 / 首屏图在第一次上屏之前一次摆好。
    func setupIfPossible() {
        guard session.hasPages, bounds.width >= 200, bounds.height >= 100, let lay = loadLayout() else { return }
        pageLayout = lay
        follower.pageCount = lay.pageCount
        canvasMarginState = CanvasMargin.margin(overflow: session.inkOverflow())
        fitBasis = fitAvail
        lastFitAvail = fitBasis
        let z = min(max(session.restoreZoom, zoomMin), zoomMax)
        userZoomed = z > 1.001
        relayouting = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutDocument()
        scrollView.zoomScale = z
        let a = session.scrollAnchor
        lastAppliedSeq = a?.seq ?? 0
        let hfrac = session.readHFrac > 0.0001 ? CGFloat(session.readHFrac) : session.restoreHFrac
        scroll(toPage: a?.page ?? 0, frac: a?.frac ?? 0, hfrac: hfrac)
        relayouting = false
        didSetup = true
        appearAt = CACurrentMediaTime()
        updateRealized()
        CATransaction.commit()
        lastEmitted = lay.locate(docY: topDocY)
        scheduleSettle(after: 0)
        DispatchQueue.main.async { [weak self] in if let self, !self.tornDown { self.onSetup() } }
    }

    /// 宽度变了（旋转 / 分屏 / 侧栏开合）：按新宽度重定基准，顶部那一处钉住。
    func refit() {
        guard let layout = pageLayout, didSetup else { return }
        let newFit = fitAvail
        lastFitAvail = newFit
        guard abs(newFit - fitBasis) > 0.5 else { return }
        let anchor = lastEmitted ?? layout.locate(docY: topDocY)
        let hfrac = CGFloat(session.readHFrac)
        let newZoom = userZoomed ? min(max(pageW / newFit, zoomMin), zoomMax) : 1
        relayout {
            // 先回到 1 倍再改尺寸：带着变换改 bounds，滚动视图会按旧倍率算一次内容大小
            scrollView.zoomScale = 1
            fitBasis = newFit
            layoutDocument()
            scrollView.zoomScale = newZoom
            scroll(toPage: anchor.page, frac: anchor.frac, hfrac: userZoomed ? hfrac : 0)
        }
        lastEmitted = (anchor.page, anchor.frac)
        scheduleSettle()
    }

    /// 「重排 + 钉回」：途中的位置通知不理，钉回后按最终几何摆一次。
    func relayout(_ body: () -> Void) {
        relayouting = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        relayouting = false
        geometryChanged()
        CATransaction.commit()
    }

    func geometryChanged() {
        updateRealized()
        layoutOverlay()
        session.readHFrac = pageW > 0 ? Double(max(0, scrollView.contentOffset.x) / pageW) : 0
    }

    /// 滚到某页某比例（贴在导航栏下沿）。
    func scroll(toPage page: Int, frac: Double, hfrac: CGFloat?) {
        guard let layout = pageLayout else { return }
        let inset = scrollView.adjustedContentInset
        let y = layout.docY(page: page, frac: frac) * ds * zoom - inset.top
        let x = hfrac.map { $0 * pageW } ?? scrollView.contentOffset.x
        let maxY = max(-inset.top, scrollView.contentSize.height + inset.bottom - scrollView.bounds.height)
        let maxX = max(-inset.left, scrollView.contentSize.width + inset.right - scrollView.bounds.width)
        scrollView.contentOffset = CGPoint(x: min(max(x, -inset.left), maxX), y: min(max(y, -inset.top), maxY))
    }

    /// 刚落位时导航栏高度可能还没定，内边距随后才变：头一秒里照原来那一处重新摆，之后（点一下收起导航栏）页面不动。
    func scrollViewDidChangeAdjustedContentInset(_ scrollView: UIScrollView) {
        guard didSetup, !relayouting, CACurrentMediaTime() - appearAt < 1, !scrollView.isTracking, let at = lastEmitted else { return }
        relayout { scroll(toPage: at.page, frac: at.frac, hfrac: nil) }
    }

    // MARK: UIScrollViewDelegate

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { docView }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard didSetup, !tornDown, !relayouting else { return }
        geometryChanged()
        maybeEmit()
        scheduleSettle()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { follower.reset() }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        guard didSetup, !relayouting else { return }
        geometryChanged()
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        zoomAnimating = false
        userZoomed = scale > 1.001
        guard didSetup else { return }
        geometryChanged()
        maybeEmit(final: true)
        scheduleSettle(after: 0.05)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { if !decelerate { maybeEmit(final: true) } }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { maybeEmit(final: true) }

    /// 双击：没放大就以落点为中心放大到 2.5 倍，放大着就回到适合宽度。
    func toggleZoom(at docPoint: CGPoint) {
        zoomAnimating = true
        if zoom > 1.05 {
            scrollView.setZoomScale(1, animated: true)
        } else {
            let w = scrollView.bounds.width / 2.5, h = scrollView.bounds.height / 2.5
            scrollView.zoom(to: CGRect(x: docPoint.x - w / 2, y: docPoint.y - h / 2, width: w, height: h), animated: true)
        }
    }

    // MARK: 锚点（本机滚动上报、跳转落位）

    /// - final: 停下来的那一次（滚动 / 缩放结束）不受频率限制——被限掉的话，阅读进度会停在上一次上报的位置。
    func maybeEmit(final: Bool = false) {
        guard let layout = pageLayout else { return }
        let now = CACurrentMediaTime()
        guard !follower.isSuppressing, !isZooming, !relayouting, final || now - lastEmitAt >= 1.0 / 60 else { return }
        let (page, frac) = layout.locate(docY: topDocY)
        if let last = lastEmitted, last.page == page, abs(last.frac - frac) < 0.0005 { return }
        lastEmitAt = now
        lastEmitted = (page, frac)
        session.emitAnchor(page: page, frac: frac, origin: "mac")   // "mac" = 本机滚动（共用代码按它认，不惊动界面）
    }

    func incomingAnchor(_ a: ScrollAnchor?) {
        guard let a, a.origin != "mac", a.seq > lastAppliedSeq else { return }
        lastAppliedSeq = a.seq
        guard let layout = pageLayout, didSetup else { return }
        follower.pageCount = layout.pageCount
        let cur = layout.locate(docY: topDocY)
        var target = a
        if a.origin == "search" {   // 命中落在可见区中间，不贴着导航栏
            let visible = max(0, scrollView.bounds.height - scrollView.adjustedContentInset.top) / max(0.0001, ds * zoom)
            let centered = layout.locate(docY: max(0, layout.docY(page: a.page, frac: a.frac) - visible / 2))
            (target.page, target.frac) = (centered.page, centered.frac)
            matchPulsePending = true
        }
        scrollView.setContentOffset(scrollView.contentOffset, animated: false)   // 停掉惯性滚动
        follower.apply(target, currentProgress: Double(cur.page) + cur.frac)
        startFrameLink()
    }

    func followStep() {
        guard let layout = pageLayout else { follower.reset(); return }
        guard let prog = follower.step(now: CACurrentMediaTime()) else { return }
        let at = layout.locate(docY: layout.docY(progress: prog))
        scroll(toPage: at.page, frac: at.frac, hfrac: nil)
        lastEmitted = (at.page, at.frac)   // 重排（旋转 / 分屏）按它钉回：不跟着记的话，跳转后一转屏幕就回到跳转前
        if matchPulsePending, !follower.isActive {
            matchPulsePending = false
            beginMatchPulseAnimation()
        }
    }

    // MARK: 帧驱动（跟随 / 命中闪烁，做完就停）

    func startFrameLink() {
        guard frameLink == nil else { return }
        let l = CADisplayLink(target: FrameTarget { [weak self] in self?.frameStep() }, selector: #selector(FrameTarget.step))
        l.add(to: .main, forMode: .common)
        frameLink = l
    }

    private func frameStep() {
        if follower.isActive { followStep() }
        if isMatchPulsing { stepMatchPulse() }
        autoScrollForHandle()
        if !follower.isActive, !isMatchPulsing, handleDrag == nil { stopFrameLink() }
    }

    func stopFrameLink() {
        frameLink?.invalidate()
        frameLink = nil
    }

    // MARK: 订阅

    /// `@Published` 在写入**之前**发：读会话的回调一律挪到下一拍。
    private func on<P: Publisher>(_ p: P, _ f: @escaping (ReaderView) -> Void) where P.Failure == Never {
        p.receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { if let self, !self.tornDown { f(self) } }
        }.store(in: &bag)
    }

    private func installObservers() {
        on(session.$foreignAnchor) { $0.incomingAnchor($0.session.foreignAnchor) }
        on(session.$strokes) { $0.syncInk(.strokes) }
        on(session.$inkLayers) { $0.syncInk(.strokes) }
        on(session.$liveStroke) { $0.syncInk(.live) }
        on(session.$highlights) { $0.refreshMarks() }
        on(session.$textNotes) { $0.refreshMarks(); $0.layoutOverlay() }
        on(session.$noteTypes) { $0.refreshMarks(); $0.layoutOverlay() }
        on(session.$imageNotes) { $0.layoutOverlay() }
        on(session.$bookmarks) { $0.layoutOverlay() }
        on(session.$reviewMarks) { $0.layoutOverlay() }
        on(session.$scratchPads) { $0.layoutOverlay() }
        on(session.$searchMatches) { $0.refreshMarks() }
        on(session.$currentMatchIndex) { $0.refreshMarks() }
        on(session.$ocrRuns) { $0.refreshMarks() }
        on(NightMode.changes) { v in
            guard NightMode.isOn != v.nightLive else { return }
            v.nightLive = NightMode.isOn
            v.backgroundColor = v.voidColor
            guard v.didSetup else { v.imagesNight = v.nightLive; v.applyNightColors(); return }
            v.scheduleNightRender()
        }
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (v: ReaderView, _) in v.refreshMarks() }
        let cid = clientID
        session.renderClients[cid] = { [weak self] in self?.releaseRetainers() }
    }

    // MARK: 拆除

    func releaseRetainers() {
        stopFrameLink()
        settleWork?.cancel(); settleWork = nil
    }

    func teardown() {
        guard !tornDown else { return }
        endStroke(cancelled: false)
        tornDown = true
        releaseRetainers()
        follower.reset()
        bag.removeAll()
        PageHoldings.shared.remove(client: clientID)
        slots.stopWanting()
        session.renderClients.removeValue(forKey: clientID)
        releaseRenderCache()
    }
}

/// `CADisplayLink` 会强引用它的目标：中间隔一层，免得阅读视图被它吊着。
private final class FrameTarget: NSObject {
    let body: () -> Void
    init(_ body: @escaping () -> Void) { self.body = body }
    @objc func step() { body() }
}
