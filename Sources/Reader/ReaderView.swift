import AppKit
import Combine
import PDFKit
import QuartzCore
import UniCore

/// AppKit 版阅读区（`APPKIT-REWRITE-PLAN.md` §3，2026-09 替代原 SwiftUI 版阅读区）。
///
/// 结构：`ReaderScrollView` → `ReaderClipView` → `ReaderDocumentView`（flipped）→ 每页一组 `PageLayerGroup`。
///
/// **坐标约定**（全文件只有这一套）：
///  · 布局单位 = `PageLayout` 的文档单位（参考宽 1000）；
///  · 文档坐标 = 文档视图的点，页宽恒为 `fitBasis`（fit 宽）——`ds = fitBasis / refWidth` 把布局单位换成文档坐标；
///  · 缩放 = 滚动视图的 `magnification`（= SwiftUI 版的 `zoom`，相对 fit 的倍率），屏幕页宽 = `fitBasis × zoom`；
///  · 视图点 = 屏幕点；`contentInsets`（只有上 = 工具栏；Inspector 是真分栏，不叠在阅读区上）是视图点，换成文档坐标要 ÷ zoom。
///
/// 五条硬指标怎么落在 AppKit 上见方案 §3.2；本文件只放几何、实化、位置与生命周期，
/// 出图在 `+Render`、缩放在 `+Zoom`、锚点与跟随在 `+Follow`。
@MainActor
final class ReaderView: NSView {
    let session: DocSession
    let app: AppModel
    let workspace: WorkspaceManager
    /// 显示身份（`DocSession.displayKey`）：页图缓存键的 doc 部分。换了就整个换一个 `ReaderView`。
    let docKey: String

    // MARK: 宿主给的输入

    /// 工具栏占掉的顶部高度（视图点）。页面从它下面开始、滚上去从它底下透过去。
    var topInset: CGFloat = 0 { didSet { if oldValue != topInset { applyInsets() } } }
    var isActiveWindow = false { didSet { if oldValue != isActiveWindow { activeWindowChanged() } } }
    var interpEnabled = true { didSet { follower.interpEnabled = interpEnabled } }

    // MARK: 视图

    let scrollView = ReaderScrollView()
    let clipView = ReaderClipView()
    let docView = ReaderDocumentView()

    // MARK: 布局 / 缩放状态

    /// 页面布局（纯数学，`PageLayout`）。不叫 `layout`：那是 `NSView.layout()`。
    var pageLayout: PageLayout?
    /// fit 基准宽（文档坐标里的页宽）。窗口 / 面板宽度变了、稳定后重定（`refit`）。
    var fitBasis: CGFloat = 0
    /// 用户缩放过（捏合 / ⌘± / ⌘滚轮）：宽度变化时保持屏幕页宽，而不是重新 fit。
    var userZoomed = false
    /// 画板模式每侧页边（页宽的倍数），见 `CanvasMargin`。
    var canvasMarginState: Double = CanvasMargin.step
    let zoomMin: CGFloat = 0.25
    let zoomMax: CGFloat = 6
    let basePixelCap = 2800
    /// 「这个宽度不可能是真实布局」的下限：落位前的占位几何别拿来定基准（开窗一瞬页面很小再放大）。
    let minPlausibleWidth: CGFloat = 200

    // MARK: 实化 / 页图

    var realized: ClosedRange<Int> = 0...0
    var didRealize = false
    var groups: [Int: PageLayerGroup] = [:]
    var pool: [PageLayerGroup] = []
    /// 整页基图（宽度按屏幕像素精确取、夹在 200 与 `basePixelCap` 之间，`PageImageSlots`；高清贴片另在 `tiles`）。
    lazy var slots: PageImageSlots = {
        let s = PageImageSlots(clientID: clientID, kind: .reader, policy: .exact(min: 200, cap: basePixelCap))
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
    /// 允许留图的页范围（实化窗口 ± 余量）。迟到的渲染完成按它守门。
    var keepRange: ClosedRange<Int> = 0...Int.max
    /// 渲染引擎的多窗口 wanted 隔离键。
    let clientID = UUID().uuidString
    // 夜间模式「原地反转」
    var nightLive = false
    var imagesNight = false
    var nightFlipping = false
    /// 正在反转时夜间模式又切了一次：这一轮做完再来一轮。
    var nightFlipPending = false
    // 扫描页增强（`ScanEnhance`）：当前生效的参数（没开为 nil）。变了之后屏幕上的旧图先留着（只替换不清空），
    // 记进 `stale*`，等新图到了逐页换掉；`hasTargetImage` / 贴片复用判断都要看它。
    var enhanceLive: ScanEnhanceParams?
    var staleImages = Set<Int>()
    var staleTiles = Set<Int>()
    var enhanceWork: DispatchWorkItem?
    var enhanceSig: String? { enhanceLive?.signature }

    // MARK: 滚动 / 锚点

    let follower = ScrollFollower()
    var lastAppliedSeq = 0
    var lastEmitAt: CFTimeInterval = 0
    var lastEmitted: (page: Int, frac: Double)?
    var matchPulsePending = false

    /// **正在换基准 / 重排（半成品状态），此刻算出来的位置不作数**（2026-09-21 定，用户报「阅读进度跑到别的页」
    /// 的根因）：`refit` / `rebase` / `applyZoom` 都是「先按新基准重排文档视图、再把画面钉回原处」，
    /// 而改 `fitBasis`、`docView.frame`、`magnification` 每一步都会**同步**触发 clip view 的 bounds 通知 →
    /// `maybeEmit()` 拿**新基准**去解读**还没校正的旧滚动偏移**，算出一个离谱的页码当成「用户滚动到这里」
    /// 上报、存进库（实测 fit 1385→1085 那一次：真实 p88 被报成 p112，画面随后钉回 p88，库里那条错的没人纠正，
    /// 切走再回来就落在 p112）。
    ///
    /// 🔴 原来各处在**重排做完之后**才设的 0.3 秒禁报窗口挡不住这中间的自发上报，必须有这道门（那个窗口 2026-12-10 删了，
    /// 量过：程序化缩放 / 重排 / 跳转后窗口里来的位置通知都是同一处，它只会挡掉用户紧接着的滚动，清理方案第 78 项）。
    /// 只许 `relayout(_:)` 和首次落位（`setupIfPossible`）开关它。
    var relayouting = false

    // MARK: 缩放

    var isLiveMagnifying = false
    var zoomAnim: ZoomAnimState?
    /// ⌘+滚轮缩放进行中：从第一下到停手 0.15s（滚轮没有「结束」事件，`commandWheel` / `wheelZoomEnded`）。
    var isWheelZooming = false
    var wheelZoomEnd: DispatchWorkItem?

    // MARK: 交互状态（第 2 步：选区 / 框选 / 笔记 / 截图……）

    /// 覆盖层：图钉、气泡、框选路径、橡皮圈等屏幕固定尺寸的东西（`ReaderOverlayView`）。
    let overlay = ReaderOverlayView()
    /// 文字选区（归一化逐页行框 + 原文）。镜像给 MCP（`session.currentSelection`），变了就重画涉及的页。
    var selection: TextSelection? { didSet { selectionChanged(from: oldValue) } }
    /// 框选（笔迹 / 注解）选中集与进行中的形态（文档坐标）。
    var lassoSelection: LassoSelection? { didSet { updateLassoOverlay() } }
    var lassoPath: [CGPoint]?
    var lassoGhostOffset: CGSize = .zero
    var lassoGhostScale: LassoScale?
    /// ⌘+拖框选文字的虚线框（文档坐标）与合并用的逐页命中（见 `+TextSelect`）。
    var boxSelectDrag: (start: CGPoint, current: CGPoint)?
    var boxSelectPages: [Int: [BoxSelectItem]] = [:]
    var boxSelectStrokeBase: [Int: [BoxSelectItem]] = [:]
    /// 点开着的 tap 模式笔记（瞬态、不落库）。
    var expandedNotes: Set<UUID> = [] { didSet { if oldValue != expandedNotes { layoutOverlay() } } }
    /// 指针悬停在哪枚图钉上（hover 模式的展开条件）。
    var hoveredNote: UUID? { didSet { if oldValue != hoveredNote { layoutOverlay() } } }
    var highlightPopover: NSPopover?
    /// 指针此刻在文档坐标里的位置（右键「在此……」、⌘V 落点用）。出了阅读区为 nil。
    var cursorDoc: CGPoint?
    /// 当前这次鼠标拖拽（按下时建，松手清）。
    var mouseTrack: MouseTrack?
    /// 搜索命中切换闪烁（0 → 1）。
    var matchPulseT: CGFloat = 1
    var matchPulseStart: CFTimeInterval = 0
    /// 截图框（文档坐标）与这次是不是 ⌥ 临时触发 / 存为图片笔记。
    var snipRect: (start: CGPoint, end: CGPoint)?
    /// 当前弹着的编辑 sheet（批注 / 图片笔记 / 看大图）。
    var currentSheet: NSWindow?
    /// 拖进阅读区的**非图片**文件（PDF）交给窗口层入库。图片自己收成图片笔记。
    var onDropFiles: ([URL]) -> Void = { _ in }
    /// 批注气泡正文里点了指向本工作区的链接（笔记 / 书 / 书页 / 批注）：由所在窗格打开（`ReaderPaneController.openLink`）。
    var onOpenLink: (LinkTarget) -> Void = { _ in }

    // MARK: 生命周期

    var didSetup = false
    var tornDown = false
    var appearAt: CFTimeInterval = 0
    var lastFitAvail: CGFloat = 0
    var settleWork: DispatchWorkItem?
    var refitWork: DispatchWorkItem?
    var frameLink: CADisplayLink?
    var bag = Set<AnyCancellable>()
    var observers: [NSObjectProtocol] = []

    init(session: DocSession, app: AppModel, workspace: WorkspaceManager, docKey: String) {
        self.session = session
        self.app = app
        self.workspace = workspace
        self.docKey = docKey.isEmpty ? "untitled" : docKey
        super.init(frame: .zero)
        wantsLayer = true
        nightLive = NightMode.isOn
        imagesNight = nightLive
        enhanceLive = ScanEnhance.params(for: session.contentHash)

        scrollView.contentView = clipView
        scrollView.documentView = docView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.allowsMagnification = true
        scrollView.minMagnification = zoomMin
        scrollView.maxMagnification = zoomMax
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.drawsBackground = true
        scrollView.backgroundColor = voidColor
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        clipView.postsBoundsChangedNotifications = true
        addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        scrollView.onCommandWheel = { [weak self] factor, p in self?.commandWheel(factor: factor, docPoint: p) ?? false }
        scrollView.floatHost = overlay.floatHost   // 图钉 / 笔记卡片插在页面与工具栏边缘效果之间
        overlay.translatesAutoresizingMaskIntoConstraints = false
        addSubview(overlay)
        NSLayoutConstraint.activate([
            overlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: trailingAnchor),
            overlay.topAnchor.constraint(equalTo: topAnchor),
            overlay.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        docView.host = self
        follower.interpEnabled = interpEnabled
        follower.onSettled = { [weak self] in if let self, !self.tornDown { self.updateRealized() } }
        installObservers()
        installInteraction()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    // MARK: 颜色

    var paperColor: CGColor { ReaderPalette.paper(night: nightLive) }
    /// 页与页之间 / 未实化区域的底色（`ReaderPalette`）。
    var voidColor: NSColor { ReaderPalette.void(night: nightLive) }

    /// 此刻是哪套外观（标记层里的系统动态色要跟着重画）。
    var appearanceKey: String { effectiveAppearance.name.rawValue }
    /// 系统动态色按本视图的外观定下来。
    func resolved(_ c: NSColor) -> CGColor {
        var out = c.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { out = c.cgColor }
        return out
    }
    /// 缩略图那份页图的宽度（目标宽度还没出来时拿它先顶上）。
    static var thumbnailPixelWidth: Int { ThumbnailListNSView.pixelWidth }
    /// 窗口事件点 → 文档坐标。
    func docPoint(of event: NSEvent) -> CGPoint { docView.convert(event.locationInWindow, from: nil) }

    // MARK: 几何换算

    var zoom: CGFloat { scrollView.magnification }
    var ds: CGFloat { fitBasis / PageLayout.refWidth }
    var canvasMargin: Double { session.canvasMode ? canvasMarginState : 0 }
    /// 画板页边宽（文档坐标，每侧）。
    var marginDoc: CGFloat { fitBasis * CGFloat(canvasMargin) }
    var backingScale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }
    /// 屏幕上的页宽（点）。
    var pageW: CGFloat { fitBasis * zoom }

    /// fit 可用宽（视图点）：滚动视图外框宽 − 左右内容内边距（右 = 叠在阅读区上的面板）
    /// − 常驻竖滚动条占掉的那一列 − 半点余量。与内容无关 → 不会互抬成环。
    ///
    /// 🔴 **不能拿 clip view 的实测宽来算**（2026-09-21 实测定，用户报「把右侧 Inspector 拖到最宽，
    /// 阅读区竖滚动条就没了，滚轮滚也不回来，而且不是每次都出现」）：clip 的宽度是 AppKit 摆放滚动条
    /// （tile）的**结果**，而页宽又是它的**输入**——两边互相追。fit 模式下页宽正好等于视口宽，横滚动条
    /// 就卡在「要不要出现」的边界上（日志里它一会儿显一会儿藏），而
    /// 「clip 占满整宽 + 页宽 = 整宽 + 竖条没有自己那一列」是个**自洽且稳定**的解：
    /// 不透明的页面正好盖在竖滚动条上，滑块其实一直好好的（`可用=true`、矩形也对），只是被压住了，
    /// 所以怎么滚都不会露出来。按外框算就与 tile 的结果无关，这个坏解也就不存在了。
    var fitAvail: CGFloat {
        let ci = scrollView.contentInsets
        // 常驻滚动条（系统设置「始终显示滚动条」或接了鼠标）实打实占掉一列；覆盖式是浮在内容上的，不占（`FitWidth.available`）
        let legacy = scrollView.scrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        return max(1, FitWidth.available(frameWidth: scrollView.frame.width, insetLeft: ci.left, insetRight: ci.right, legacyScroller: legacy))
    }

    /// 此刻可见的那块（文档坐标，含工具栏底下）。
    var visibleDocRect: CGRect { clipView.bounds }
    /// 页图层挂在哪。
    var pageHostLayer: CALayer? { docView.layer }
    func setDocumentSize(_ size: CGSize) {
        let f = NSRect(origin: .zero, size: size)
        if docView.frame != f { docView.frame = f }
    }

    func pageFrame(_ i: Int) -> CGRect {
        guard let layout = pageLayout else { return .zero }
        return CGRect(x: marginDoc, y: layout.offsets[i] * ds, width: fitBasis, height: layout.heights[i] * ds)
    }

    /// 顶部内边距（工具栏，查找栏开着再加它）折成文档坐标。
    var insetTopDoc: CGFloat { visibleTopInset / max(0.0001, zoom) }

    /// 视口顶边（工具栏下沿）对应的布局单位 docY——锚点、当前页都按它算。
    var topDocY: CGFloat { (clipView.bounds.minY + insetTopDoc) / max(0.0001, ds) }

    // MARK: 内边距

    /// 第一页上方留白（视图点）：与页间距同宽，滚到顶时第一页不贴着工具栏下沿（Preview 同款，可以再往下拖一点）。
    static let topGap: CGFloat = PageLayout.gap

    /// ⌘F 查找栏（`FindBar`）开着时占掉的高度。系统把查找栏摆在 `contentInsets.top` 那条线上，再把 clip 的内边距
    /// 加上栏高（2026-12-13 离屏实测：滚动视图上边距 74 → 栏顶在 74、clip 内边距 110），所以看得见的顶边 = 上边距 + 栏高。
    var findBarInset: CGFloat {
        scrollView.isFindBarVisible ? (scrollView.findBarView?.frame.height ?? 0) : 0
    }

    /// 内容看得见的顶边（视图点）：工具栏 + 第一页上方留白 + 查找栏。
    var visibleTopInset: CGFloat { scrollView.contentInsets.top + findBarInset }

    func applyInsets() {
        // 查找栏开着时不留那条空白：系统把栏摆在上边距那条线上，留了空白栏就悬在工具栏下面、中间漏出一条页面
        // （2026-12-13 用户报「搜索栏悬空了，要连着标签」）；第一页紧贴查找栏下沿，栏本身就是分隔。
        let top = topInset + (scrollView.isFindBarVisible ? 0 : Self.topGap)
        let ci = scrollView.contentInsets
        if ci.top != top || ci.right != 0 || ci.left != 0 || ci.bottom != 0 {
            scrollView.contentInsets = NSEdgeInsets(top: top, left: 0, bottom: 0, right: 0)
        }
        // 🔴 竖滚动条排在工具栏**下方**（布局上让开，不是压在它底下：用户 2026-09-20），顶端正好抵住工具栏下沿。
        // `scrollerInsets` 是在 `contentInsets` **之上再内缩一次**：内容内边距已经把滚动条推到工具栏下面了，
        // 这里再写一遍工具栏高度就会多推一整个工具栏（实测滑块起点又低了 60pt）。只需把那点顶部留白抵掉。
        let scrollerTop = -Self.topGap
        let si = scrollView.scrollerInsets
        if si.top != scrollerTop || si.bottom != 0 {
            scrollView.scrollerInsets = NSEdgeInsets(top: scrollerTop, left: 0, bottom: 0, right: 0)
        }
        needsLayout = true
    }

    // MARK: 布局

    override func layout() {
        super.layout()
        guard !tornDown else { return }
        if !didSetup {
            setupIfPossible()
            return
        }
        retileIfScrollersOverlapContent()
        let avail = fitAvail
        if abs(avail - lastFitAvail) > 0.5 {
            lastFitAvail = avail
            scheduleRefit()
        }
    }

    /// 常驻滚动条与内容叠在一起时，把它们重新摆一次。
    ///
    /// 🔴 拖分隔条 / 拖窗口期间 AppKit **不保证**重新摆放滚动条（tile）：clip view 占满整宽、
    /// 常驻竖滚动条压在内容上面，而页面是不透明的，正好把它盖住——表现是**拖动过程中竖滚动条不见了、
    /// 松手才回来**（2026-09-21 实测：`clip框(0,0 1200×907)` 与 `竖条框(1183,52 17×838)` 叠着，
    /// 正常时 clip 是 `1183×890`；日志里有几帧它自己又 tile 了，所以时有时无）。
    /// 只在**确实叠上了**时叫一次 `tile()`：
    /// 🔴 覆盖式滚动条本来就浮在内容上（叠着是对的），也**不能**对它叫 `tile()`——会把布局搅乱
    /// （滑块变成一小块方块卡在角上，见 `PITFALLS.md` P-SCROLL-01），所以先按样式挡掉。
    private func retileIfScrollersOverlapContent() {
        guard scrollView.scrollerStyle == .legacy else { return }
        let content = clipView.frame
        let overlaps: (NSScroller?) -> Bool = { s in
            guard let s, !s.isHidden else { return false }
            return content.intersects(s.frame.insetBy(dx: 0.5, dy: 0.5))
        }
        guard overlaps(scrollView.verticalScroller) || overlaps(scrollView.horizontalScroller) else { return }
        scrollView.tile()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            teardown()
        } else {
            needsLayout = true
        }
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        refitNow()
    }

    /// 跳过 `scheduleRefit` 的防抖，按当前宽度立刻重排（拖窗口结束、Inspector 开合收尾这类一次性动作）。
    func refitNow() {
        guard didSetup else { return }
        refitWork?.cancel(); refitWork = nil
        refit()
    }

    /// 首次落位：布局就绪、宽度可信时一次性摆好基准 / 缩放 / 位置 / 首屏图——都在第一次上屏之前，
    /// 所以切标签回来不会先白一帧（SwiftUI 版为此专门做过「快照种子」，AppKit 里天然同步）。
    func setupIfPossible() {
        guard session.pdf != nil, bounds.width >= minPlausibleWidth, clipView.frame.width >= minPlausibleWidth else { return }
        guard let lay = loadLayout() else { return }
        pageLayout = lay
        follower.pageCount = lay.pageCount
        appearAt = CACurrentMediaTime()
        canvasMarginState = CanvasMargin.margin(overflow: session.inkOverflow())
        session.canvasMarginLive = session.canvasMode ? canvasMarginState : 0

        applyInsets()
        fitBasis = fitAvail
        lastFitAvail = fitBasis
        // 缩放：库里恢复的倍率（`restoreZoom`）
        let z = clampZoom(session.restoreZoom)
        userZoomed = abs(z - 1) > 0.001

        relayouting = true                       // 首次落位同样是「摆好之前不作数」（同 `refit`）
        defer { relayouting = false }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutDocument()
        scrollView.magnification = z
        // 位置：会话记着的锚点（恢复进度 / 切标签 / 目录跳转）直接到位，不走跟随动画
        if let a = session.scrollAnchor {
            lastAppliedSeq = a.seq
            let hfrac = session.readHFrac > 0.0001 ? CGFloat(session.readHFrac)
                      : (session.restoreHFrac > 0.0001 ? session.restoreHFrac : 0)
            scroll(toPage: a.page, frac: a.frac, hfrac: hfrac)
            DiagLog.progress("首帧 落到 \(DiagLog.pos(a.page, a.frac)) 锚点=\(a.origin)#\(a.seq) "
                + String(format: "zoom=%.3f hfrac=%.3f fit=%.1f ", Double(z), Double(hfrac), Double(fitBasis))
                + "共\(lay.pageCount)页 \(DiagLog.doc(session.documentId, session.title))")
        } else {
            scroll(toPage: 0, frac: 0, hfrac: 0)
            DiagLog.progress("首帧 没有锚点 → 回到 p1 顶端 "
                + String(format: "zoom=%.3f fit=%.1f ", Double(z), Double(fitBasis))
                + "共\(lay.pageCount)页 \(DiagLog.doc(session.documentId, session.title))")
        }
        didSetup = true
        updateRealized()
        CATransaction.commit()

        // 落位的那一处记成「上次发出的」：之后窗口上屏、内边距定下来时的位置通知是同一处，不必再发一次
        lastEmitted = lay.locate(docY: topDocY)
        scheduleSettle(after: 0)
        // 链接要展开的笔记气泡：存着的现在送过来，之后的当场送到
        session.revealNote.receive { [weak self] id in self?.expandedNotes.insert(id) }.store(in: &bag)
    }

    // MARK: 滚动定位

    /// 让文档坐标点 `origin` 成为 clip view 的 bounds 原点（经系统夹取），并同步滚动条。
    func scrollClip(to origin: NSPoint) {
        let r = clipView.constrainBoundsRect(NSRect(origin: origin, size: clipView.bounds.size))
        clipView.scroll(to: r.origin)
        scrollView.reflectScrolledClipView(clipView)
    }

    /// 滚到某页某比例（贴在工具栏下沿）。`hfrac` = 横向滚动占页宽的比例（nil = 保持当前横向）。
    func scroll(toPage page: Int, frac: Double, hfrac: CGFloat?) {
        guard let layout = pageLayout else { return }
        let y = layout.docY(page: page, frac: frac) * ds - insetTopDoc
        let x = hfrac.map { $0 * fitBasis } ?? clipView.bounds.minX
        scrollClip(to: NSPoint(x: x, y: y))
    }

    // MARK: 宽度变化（硬指标 3/4：不闪、不跳）

    /// 宽度变了（窗口 / 侧栏 / Inspector）。拖窗口期间冻结（结束时 `viewDidEndLiveResize` 一次处理）；
    /// 其余变化稳定 0.2s 后处理；刚出现的 1.5s 内（窗口帧恢复、分栏落位）不防抖，直接到位。
    func scheduleRefit() {
        guard didSetup else { return }
        refitWork?.cancel(); refitWork = nil
        if inLiveResize { return }
        if CACurrentMediaTime() - appearAt < 1.5 { refit(); return }
        let work = DispatchWorkItem { [weak self] in
            self?.refitWork = nil
            self?.refit()
        }
        refitWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    /// 按新宽度重定基准，顶部文档点钉住。fit 模式：页宽跟着新宽度走；缩放过：屏幕页宽不变。
    func refit() {
        guard let layout = pageLayout, didSetup else { return }
        let newFit = fitAvail
        lastFitAvail = newFit
        guard abs(newFit - fitBasis) > 0.5 else { return }
        let anchor = layout.locate(docY: topDocY)
        let hfrac = fitBasis > 0 ? max(0, clipView.bounds.minX) / fitBasis : 0
        let oldPageW = pageW
        let oldFit = fitBasis
        let newZoom = userZoomed ? clampZoom(oldPageW / newFit) : 1
        relayout {
            fitBasis = newFit
            layoutDocument()
            scrollView.magnification = newZoom
            scroll(toPage: anchor.page, frac: anchor.frac, hfrac: userZoomed ? hfrac : 0)
        }
        lastEmitted = (anchor.page, anchor.frac)   // 位置没变（钉住的就是它），别让下一次去重/跳变判断错位
        DiagLog.progress("重排(宽度变了) 钉住 \(DiagLog.pos(anchor.page, anchor.frac)) "
            + String(format: "fit %.1f→%.1f zoom=%.3f 缩放过=%@ ", Double(oldFit),
                     Double(newFit), Double(newZoom), userZoomed ? "是" : "否")
            + DiagLog.doc(session.documentId, session.title))
        scheduleSettle()
    }

    // MARK: 活跃窗口

    func activeWindowChanged() {
        guard didSetup, !isZooming else { return }
        updateRealized()
    }

    // MARK: 拆除

    /// 视图离开窗口（切标签 / 换文档 / 关窗）：放掉定时器与帧驱动，页图交回缓存、销账。幂等。
    func teardown() {
        guard !tornDown else { return }
        tornDown = true
        DiagLog.progress("阅读区拆除 最后上报=\(lastEmitted.map { DiagLog.pos($0.page, $0.frac) } ?? "无") "
            + "会话锚点=\(session.scrollAnchor.map { "\($0.origin)#\($0.seq) \(DiagLog.pos($0.page, $0.frac))" } ?? "无") "
            + DiagLog.doc(session.documentId, session.title))
        releaseRetainers()
        dismissHighlightPopover()
        dismissSheet()
        follower.reset()
        bag.removeAll()
        NotificationCenter.default.removeObserver(self)
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers.removeAll()
        PageHoldings.shared.remove(client: clientID)
        slots.stopWanting()
        session.renderClients.removeValue(forKey: clientID)
        releaseRenderCache()
    }

    /// 放掉会长期持有本视图的东西（帧驱动、防抖任务）。`DocSession.teardown` 关窗时也会经 `renderClients` 调到。
    func releaseRetainers() {
        stopFrameLink()
        settleWork?.cancel(); settleWork = nil
        refitWork?.cancel(); refitWork = nil
    }
}

/// 命令式缩放动画的状态（⌘± / 工具栏 / ⌘0 / 1:1）：**log 空间匀速直线**，0.18s，连点只换目标不重置速度。
/// 🔴 不许加缓动（用户 2026-09-02 定：「就线性的就好了，不要弹性」）。来龙去脉：定长 smoothstep（连点会跳）
/// → 指数趋近（尾巴太长，一步 1.25× 要 750ms 才收敛）→ 临界阻尼弹簧 → 匀速直线。匀速的好处在于连点不跳：
/// 没有「起步阶段」，改目标只换斜率；带缓动的版本每次改目标都等于把速度归零重来一次，所以一跳一跳。
struct ZoomAnimState {
    var from: CGFloat
    var target: CGFloat
    var progress: CGFloat = 0
    var lastT: CFTimeInterval
    /// 锚点：文档坐标里的点 + 它在 clip view 里的视图位置（屏幕不动点）。
    var anchorDoc: NSPoint
    var anchorView: NSPoint
    /// 非 nil（⌘0）：到位后把 fit 基准重定为这个宽度、倍率归 1（屏幕页宽不变，零跳变）。
    var fitAfter: CGFloat?
}
