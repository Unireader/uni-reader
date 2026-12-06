import AppKit
import QuartzCore
import UniCore

// MARK: - 零闪烁纪律：阅读区的图层一律没有隐式动画

/// 阅读区所有图层的基类：`action(forKey:)` 恒为 nil = **没有任何隐式动画**（换图、改 frame、改透明度都是瞬时的）。
/// 对应 SwiftUI 版的「零闪烁纪律 4：阅读区无隐式动画」（`PDF-VIEWER-REBUILD-PLAN.md` §3）。
/// 比每次包 `CATransaction.setDisableActions(true)` 更稳：哪条代码路径改了图层都不会漏。
class QuietLayer: CALayer {
    override func action(forKey event: String) -> CAAction? { nil }

    override init() {
        super.init()
        // 只按需重画（换数据 / 换清晰度时显式 setNeedsDisplay），bounds 变了只拉伸已有内容
        needsDisplayOnBoundsChange = false
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    /// `draw(in:)` 里统一用「左上原点、y 向下」画（与 SwiftUI 版、页内归一化坐标一致）。
    /// 挂在 flipped 视图下的图层，Core Animation 已经给了 y 向下的上下文（`contentsAreFlipped()` 为真）；
    /// 万一不是（比如被挂到别处），这里补翻一次，保证两种情况画出来都一样。
    func yDown(_ ctx: CGContext) {
        guard !contentsAreFlipped() else { return }
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
    }
}

// MARK: - 笔迹层

/// 一页的笔迹（已落的一批，或正在写的那一笔）。在**文档坐标**里按 fit 页宽画——缩放由滚动视图整体放大，
/// 缩放过程中只拉伸这张位图、一笔都不重画（SwiftUI 版为此专门做过「位图快照」，这里是天然的）；
/// 缩放停下后 `contentsScale` 换成新倍率再画一次，由糊变清（用户认可的「先糊一点，然后再更新」）。
///
/// 画板模式：图层比页宽两侧各多 `margin`，页的左边缘落在 x = margin（跨页边的一笔整条画在同一层）。
final class PageInkLayer: QuietLayer {
    var strokes: [InkStroke] = []
    var margin: CGFloat = 0
    /// 只画整层里的一块（正在写的那一笔用，见 `PageLayerGroup.layoutLive`）：这块在整层（页 + 页边）里的位置。
    /// nil = 图层就是整层。非 nil 时图层的 frame 只有这一块，`fullSize` 是整层的尺寸（坐标换算按它）。
    var paintBox: CGRect?
    var fullSize: CGSize = .zero
    /// 缩放 / 平板拖动中的快速描边（整页分组绘制）。只有「正在写的那一笔」之外的场合才可能用到，
    /// 默认关：AppKit 版缩放时不重画，快速路径主要留给以后的实时路径。
    var fast = false
    /// 这层的内容该是哪个清晰度：已经画好的，或后台正在画的（`contentsScale` 要等图落位才换）。
    private(set) var targetScale: CGFloat = 1
    /// 整页层：这层的内容是按多大的图层画的（已经画好的，或后台正在画的）。页框变了（重排 / 画板页边）它就对不上，
    /// 由阅读区按新尺寸重画（`needsResize` → `ReaderView.refreshResizedInk`）。`.zero` = 没有内容。
    private(set) var targetSize: CGSize = .zero
    /// 整页层的图层尺寸变了、内容还是按旧尺寸画的（拉伸着），要按新尺寸重画。
    var needsResize: Bool { paintBox == nil && !strokes.isEmpty && targetSize != bounds.size }
    private var pending: Operation?

    /// 笔迹后台出图的队列（两路并行：一页最多约 64MB，别让好几页同时攥着）。
    private static let renderQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "PageInkLayer.render"
        q.maxConcurrentOperationCount = 2
        q.qualityOfService = .userInitiated
        return q
    }()

    /// 只剩「正在写的那一笔」（`paintBox` 非 nil）走这里：外框那么大的小图层，现画最省事。
    /// 整页层不走这里——一律画成位图再换上（`redraw` / `append` / `redrawInBackground`），见 `redraw` 的说明。
    override func draw(in ctx: CGContext) {
        guard !strokes.isEmpty else { return }
        // 自测：画了几次、每次多少像素（正在写的那一笔只占外框，见 `PageLayerGroup.layoutLive`）
        let px = Int(bounds.width * bounds.height * contentsScale * contentsScale)
        if paintBox != nil { Probe.hit("ink.live.draw"); Probe.hit("ink.live.px", px) }
        else { Probe.hit("ink.layer.draw"); Probe.hit("ink.layer.px", px) }   // 整页层不该走到这里（自测会数到）
        yDown(ctx)
        if let box = paintBox {
            ctx.translateBy(x: -box.minX, y: -box.minY)
            Self.paint(strokes, in: ctx, size: fullSize, margin: margin, fast: fast)
        } else {
            Self.paint(strokes, in: ctx, size: bounds.size, margin: margin, fast: fast)
        }
    }

    /// 后台正在画一张、还没换上（此刻屏幕上是旧内容）。诊断用（`[LIVE]` 日志）。
    var isRenderingInBackground: Bool { pending != nil }

    /// 当场重画（这一次提交就换上）：擦除、框选移动、换页这些要立刻看到的。
    ///
    /// 整页层在主线程上画成位图再换上，**不走 `setNeedsDisplay` → `draw(in:)`**：收笔补画（`append`）要拿屏幕上那张
    /// 接着画，系统现画出来的内容读不回来。整页重画本身两条路一样贵（写满 150 笔的页约 80ms；现画那条路把真正的
    /// 光栅化推到了提交时，`draw(in:)` 里只量得到 23ms——2026-12-05 自测 `inkFullPage` / `scrollInk` 对照，见 PITFALLS）。
    /// 正在写的那一笔（`paintBox`）是外框大小的小图层，照旧现画。
    func redraw(scale: CGFloat) {
        guard paintBox == nil else {
            targetScale = scale
            if abs(contentsScale - scale) > 0.01 { contentsScale = scale }
            setNeedsDisplay()
            return
        }
        pending?.cancel()
        pending = nil
        targetScale = scale
        targetSize = bounds.size
        let img = Probe.time("ink.layer.render") {   // 自测：整页层在主线程上整页画一次（次数 / 微秒）
            Self.renderImage(strokes, size: bounds.size, margin: margin, scale: scale, fast: fast)
        }
        if Probe.enabled { Probe.hit("ink.layer.px", Int(bounds.width * bounds.height * scale * scale)) }
        contentsScale = scale
        contents = img
    }

    /// 收笔：在已经画着的笔迹后面只多了 `added` 这几笔 → 拿屏幕上那张整页位图，只把这几笔补画上去，同一次提交换上
    /// （2026-12-05，用户选的方案）。和整页重画的像素一样：笔迹按先后叠着画，新的本来就画在最上面。
    /// 屏幕上那张不能直接用（后台出图还在路上 / 清晰度变了 / 不是位图）就整页重画。
    func append(_ added: [InkStroke], scale: CGFloat) {
        let old = strokes
        strokes = old + added
        let w = Int((bounds.width * scale).rounded(.up)), h = Int((bounds.height * scale).rounded(.up))
        guard paintBox == nil, pending == nil, !needsResize, abs(targetScale - scale) <= 0.01, abs(contentsScale - scale) <= 0.01,
              let raw = contents, CFGetTypeID(raw as CFTypeRef) == CGImage.typeID else {
            redraw(scale: scale)
            return
        }
        let shown = raw as! CGImage   // 上一行已按类型核对
        guard shown.width == w, shown.height == h, let ctx = Self.bitmap(width: w, height: h) else {
            redraw(scale: scale)
            return
        }
        let img: CGImage? = Probe.time("ink.layer.append") {   // 自测：收笔补画一次（次数 / 微秒）
            ctx.setBlendMode(.copy)
            ctx.interpolationQuality = .none
            ctx.draw(shown, in: CGRect(x: 0, y: 0, width: w, height: h))   // 原样拷过来（同格式，逐字节相同）
            ctx.setBlendMode(.normal)
            ctx.interpolationQuality = .default
            Self.yDownScaled(ctx, height: h, scale: scale)
            Self.paint(added, in: ctx, size: bounds.size, margin: margin, fast: fast)
            return ctx.makeImage()
        }
        guard let img else { redraw(scale: scale); return }   // 做不出位图就整页重画，别把屏幕上的换成空的
        contents = img
        targetSize = bounds.size
    }

    /// 没有笔迹了：后台在画的作废，不留位图（别走 `setNeedsDisplay`，那会分配一整页的空白位图）。
    func clear(scale: CGFloat) {
        pending?.cancel()
        pending = nil
        targetScale = scale
        targetSize = .zero
        if abs(contentsScale - scale) > 0.01 { contentsScale = scale }
        contents = nil
    }

    /// 在后台按 `scale` 画好再换上，画好之前屏幕上留着原来那张（拉伸着，只替换不清空）。
    /// 为什么：缩放停下后每页都要按新倍率重画一遍，一页几百万像素、在主线程上画会卡住好几百毫秒
    /// （2026-10-07 采样实测，点一下放大 / 缩小就掉一串帧）。图回来时笔迹 / 尺寸 / 页边变了就扔掉。
    func redrawInBackground(scale: CGFloat) {
        pending?.cancel()
        targetScale = scale
        targetSize = bounds.size
        let strokes = self.strokes, size = bounds.size, margin = self.margin, fast = self.fast
        let op = BlockOperation()
        op.addExecutionBlock { [weak self, weak op] in
            guard let op, !op.isCancelled else { return }
            let img = Self.renderImage(strokes, size: size, margin: margin, scale: scale, fast: fast)
            DispatchQueue.main.async {
                guard let self, !op.isCancelled, self.pending === op else { return }
                self.pending = nil
                guard let img, self.strokes == strokes, self.bounds.size == size, self.margin == margin else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.contentsScale = scale
                self.contents = img
                CATransaction.commit()
            }
        }
        pending = op
        Self.renderQueue.addOperation(op)
    }

    /// 当场重画盖过还在后台画的那张（不然它晚到会把新内容换回旧的）。
    override func setNeedsDisplay() {
        pending?.cancel()
        pending = nil
        targetScale = contentsScale
        super.setNeedsDisplay()
    }

    /// 一页笔迹画进上下文（左上原点、y 向下，单位 = 文档点）。`draw(in:)` 与后台出图共用这一份。
    private static func paint(_ strokes: [InkStroke], in ctx: CGContext, size: CGSize, margin: CGFloat, fast: Bool) {
        let pw = size.width - margin * 2, ph = size.height
        guard pw > 1, ph > 1 else { return }
        let map: (InkPoint) -> CGPoint = {
            CGPoint(x: CGFloat($0.x) * pw + margin, y: CGFloat($0.y) * ph)
        }
        // 线宽基准：fit 页宽下与采集端一致（SwiftUI 版 `inkScale = zoom`，页宽 = fitBasis × zoom；
        // 这里整层在 fit 宽下画、由滚动视图放大 zoom 倍，所以传 1）
        if fast {
            InkRenderCG.drawStrokesFast(strokes, in: ctx, inkScale: 1, map: map)
        } else {
            for st in strokes { InkRenderCG.drawStroke(st, in: ctx, inkScale: 1, map: map) }
        }
    }

    /// 整页位图：与 `draw(in:)` 同一份画法，位图 = 图层尺寸 × `scale`，sRGB（同窗口色彩空间，红线 5）。
    /// 当场重画（`redraw`）与后台出图（`redrawInBackground`）共用。没有笔迹 → nil。
    private static func renderImage(_ strokes: [InkStroke], size: CGSize, margin: CGFloat,
                                    scale: CGFloat, fast: Bool) -> CGImage? {
        let w = Int((size.width * scale).rounded(.up)), h = Int((size.height * scale).rounded(.up))
        guard !strokes.isEmpty, let ctx = bitmap(width: w, height: h) else { return nil }
        yDownScaled(ctx, height: h, scale: scale)
        paint(strokes, in: ctx, size: size, margin: margin, fast: fast)
        return ctx.makeImage()
    }

    /// 一张空的整页位图（premultiplied BGRA，sRGB）。
    private static func bitmap(width w: Int, height h: Int) -> CGContext? {
        guard w > 0, h > 0 else { return nil }
        return CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!,
                         bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }

    /// 位图上下文换成「左上原点、y 向下、单位 = 文档点」（`paint` 要的坐标）。
    private static func yDownScaled(_ ctx: CGContext, height h: Int, scale: CGFloat) {
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
    }
}

// MARK: - 一页

/// 一页的图层组（帧 = 页在文档坐标里的矩形，**不含**画板页边）。从下到上：
/// 纸（含页边）→ 整页基图 → 高倍清晰贴片 → 标记层（高亮 / 批注 / 搜索命中 / 选区，第 2 步）→ 笔迹 → 正在写的一笔。
/// 图钉 / 气泡要接鼠标，是 NSView，不在这里（第 2 步）。
final class PageLayerGroup: QuietLayer {
    let paper = QuietLayer()
    let image = QuietLayer()
    let tile = QuietLayer()
    /// 标记层：高亮 / 批注标记 / 搜索命中 / 选区（`PageMarksLayer`）。
    let marks = PageMarksLayer()
    /// 当前搜索命中（矢量：切换时那 0.45 秒的闪烁每帧只改路径和颜色，不重画标记层整页位图，清理方案 P0-31）。在标记层之上、选区之下。
    let activeMatch = QuietShapeLayer()
    /// 当前选区（矢量：拖选时只换路径，不重画位图）。紧贴在标记层之上、笔迹之下——原来选区就是标记层最后画的那一样。
    let selection = QuietShapeLayer()
    let ink = PageInkLayer()
    let live = PageInkLayer()

    /// 这一组当前服务的页号（复用池里取出来时改）。
    var pageIndex = -1
    /// 整层（页 + 两侧页边）在本组里的矩形：笔迹层的 frame；正在写的那一笔按它换算坐标。
    private var wideRect: CGRect = .zero
    /// 挂着的贴片的归一化矩形（与贴片图同生死；判断「已是这块」用）。
    var tileNorm: CGRect?

    override init() {
        super.init()
        masksToBounds = false          // 画板页边的纸与笔迹要伸出页外
        for l in [paper, image, tile, marks, activeMatch, selection, ink, live] { addSublayer(l) }
        image.contentsGravity = .resize
        tile.contentsGravity = .resize
        // 缩小时用三线性 + mipmap 避免密集文字页出现噪点（同 SwiftUI 版不许用 `.low` 那条教训）
        image.minificationFilter = .trilinear
        image.magnificationFilter = .linear
        tile.minificationFilter = .trilinear
        ink.contentsGravity = .resize
        live.contentsGravity = .resize
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    /// 摆放：页矩形（文档坐标）+ 画板页边宽（文档坐标，每侧）。子层全部相对本组。
    func place(frame f: CGRect, margin: CGFloat) {
        frame = f
        let local = CGRect(origin: .zero, size: f.size)
        let wide = local.insetBy(dx: -margin, dy: 0)
        paper.frame = wide
        image.frame = local
        if marks.frame != local {
            marks.frame = local
            if !marks.isEmpty { marks.setNeedsDisplay() }
        }
        if selection.frame != local {
            selection.frame = local
            selection.path = nil   // 路径按页尺寸算的，等下一次 `refreshMarks` 重算
        }
        if activeMatch.frame != local {
            activeMatch.frame = local
            activeMatch.path = nil   // 同上
        }
        if ink.frame != wide || ink.margin != margin {
            // 只改尺寸：内容先拉伸着，按新尺寸重画由阅读区决定（`ink.needsResize` → `ReaderView.refreshResizedInk`：
            // 马上要露面的当场画、其余后台画）。别在这里 `setNeedsDisplay`——那会让整页层走回系统现画（`draw(in:)`），
            // 收笔补画也就拿不到屏幕上那张位图（2026-12-05 清理摸底发现）。
            ink.frame = wide
            ink.margin = margin
        }
        wideRect = wide
        live.margin = margin
        layoutLive(scale: live.contentsScale)
        if let n = tileNorm { placeTile(n) }
    }

    /// 调试开关：正在写的那一笔退回整页大小的图层（2026-12-05 之前的画法），用来对照排查。
    /// `defaults write tech.xvanturing.UniReader debugLiveInkFullLayer -bool true`，删掉这个键恢复。
    static var liveFullLayerForDebug: Bool { UserDefaults.standard.bool(forKey: "debugLiveInkFullLayer") }

    /// 正在写的那一笔：图层只占这一笔的外框（往外取整到 64 像素的格，写字时不必每个点都换尺寸）。
    /// - scale: 这层位图的密度（= 整页笔迹层的，见 `ReaderView.refreshLive`）。外框的起点必须落在**整像素**上：
    ///   两层的像素格都以整层左上角为原点，起点差整数个像素，同一笔在两层里画出来才逐像素一致——
    ///   收笔时从这层换到整页层看不出变化。按点取整（原来的 32pt）在倍率不是整数时会错开半个像素，
    ///   收笔那一下这一笔会轻微挪动、边缘变样，看起来是闪一下（2026-12-05 用户报「写几笔就有一笔闪一下」）。
    ///
    /// 🔴 为什么（2026-12-05 性能排查）：原来这层是整页大小，平板每来一个笔点（约 125Hz）就清空重画一整页的位图
    /// （放大后最多约 1600 万像素 ≈ 64MB），写字时主线程和内存带宽全耗在清空上。画法不变，只是位图小了。
    /// 位图密度照旧按整页算（`ReaderView.refreshLive`），落笔后与已落的笔迹一样清晰。
    func layoutLive(scale: CGFloat) {
        live.fullSize = wideRect.size
        guard !Self.liveFullLayerForDebug,
              let st = live.strokes.first, !st.points.isEmpty, wideRect.width > live.margin * 2 + 1 else {
            live.paintBox = nil
            if live.frame != wideRect { live.frame = wideRect }
            return
        }
        let pw = wideRect.width - live.margin * 2, ph = wideRect.height
        var x0 = CGFloat.infinity, y0 = CGFloat.infinity, x1 = -CGFloat.infinity, y1 = -CGFloat.infinity
        for p in st.points {
            let x = CGFloat(p.x) * pw + live.margin, y = CGFloat(p.y) * ph
            x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
        }
        // 外扩：最粗的笔型（钢笔）满压 ≈ 0.3 + 1.3 × 线宽，半宽之外再留几点余量
        let pad = CGFloat(st.width) * 1.5 + 4, s = max(scale, 0.01), grid: CGFloat = 64   // grid 单位：像素
        func down(_ v: CGFloat) -> CGFloat { (v * s / grid).rounded(.down) * grid / s }
        func up(_ v: CGFloat) -> CGFloat { (v * s / grid).rounded(.up) * grid / s }
        let bx = down(x0 - pad), by = down(y0 - pad)
        let full = CGRect(x: bx, y: by, width: up(x1 + pad) - bx, height: up(y1 + pad) - by)
            .intersection(CGRect(origin: .zero, size: wideRect.size))
        guard !full.isNull, full.width >= 1, full.height >= 1 else {
            live.paintBox = nil
            if live.frame != wideRect { live.frame = wideRect }
            return
        }
        live.paintBox = full
        let f = full.offsetBy(dx: wideRect.minX, dy: wideRect.minY)
        if live.frame != f { live.frame = f }
    }

    func placeTile(_ n: CGRect) {
        let s = bounds.size
        tile.frame = CGRect(x: n.minX * s.width, y: n.minY * s.height,
                            width: n.width * s.width, height: n.height * s.height)
    }

    func setTile(_ norm: CGRect?, image img: CGImage?) {
        tileNorm = img == nil ? nil : norm
        tile.contents = img
        if let norm, img != nil { placeTile(norm) }
    }

    /// 回收进复用池前清干净（图不留引用，免得攥着页图不放）。
    func reset() {
        image.contents = nil
        setTile(nil, image: nil)
        ink.strokes = []
        ink.clear(scale: ink.contentsScale)   // 连同后台还在画的那张一起作废
        live.strokes = []
        live.contents = nil
        live.paintBox = nil
        marks.contents = nil
        marks.marks = []
        marks.matchRects = []
        activeMatch.path = nil
        selection.path = nil
        marks.ocrBlocks = []
        marks.ocrGroups = []
        marks.ocrWatermarks = []
        pageIndex = -1
    }
}

/// 形状图层同样不许有隐式动画（改 path / 位置都瞬时生效）。覆盖层上的框选路径、选中框、橡皮圈都用它。
final class QuietShapeLayer: CAShapeLayer {
    override func action(forKey event: String) -> CAAction? { nil }
}

#if DEBUG
// MARK: - 自测用的访问口（`Sources/SelfTest/`）
extension PageInkLayer {
    /// 屏幕上这张整页位图与「此刻整页重画一遍」是否逐字节相同（核对收笔补画画出来的和整页重画一样）。
    /// 不是位图 / 尺寸不同 → false。
    func selfTestMatchesFullRender() -> Bool {
        guard let raw = contents, CFGetTypeID(raw as CFTypeRef) == CGImage.typeID else { return false }
        let shown = raw as! CGImage
        guard let full = Self.renderImage(strokes, size: bounds.size, margin: margin, scale: contentsScale, fast: fast),
              full.width == shown.width, full.height == shown.height, full.bytesPerRow == shown.bytesPerRow,
              let a = shown.dataProvider?.data, let b = full.dataProvider?.data else { return false }
        return CFDataGetLength(a) == CFDataGetLength(b) && memcmp(CFDataGetBytePtr(a), CFDataGetBytePtr(b), CFDataGetLength(a)) == 0
    }
}
#endif
