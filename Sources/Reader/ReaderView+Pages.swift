import Combine
import PDFKit
import QuartzCore
import UniCore
import UniStore

/// 阅读区里不挑平台的一半：布局来源、哪些页建图层、笔迹层怎么画怎么交接（2026-12-24 从 `ReaderView.swift` 原样挪出，
/// iOS 版的 `ReaderView`（`ios/Sources/Reader/`）同名同成员，编的是这同一份，`docs/IOS-PLAN.md §3`）。
///
/// 平台各自给：`visibleDocRect`（此刻可见的那块，文档坐标）、`setDocumentSize`、`pageHostLayer`（页图层挂在哪）、
/// `backingScale` / `zoom` / `isZooming` / `isActiveWindow`、`layoutOverlay()`。这里不许出现 NSView / UIView。
extension ReaderView {

    // MARK: 布局

    /// 布局：会话缓存 → 扫描页对齐参数 → 库里存的页高 → 现算（现算完后台回填库）。与 SwiftUI 版 `setup` 同一顺序。
    func loadLayout() -> PageLayout? {
        if let remote = session.remotePages {
            let lay = session.cachedLayout ?? PageLayout(heights: remote.aspects.map { CGFloat($0) * PageLayout.refWidth })
            session.cachedLayout = lay
            return lay
        }
        guard let pdf = session.pdf else { return nil }
        let lay: PageLayout
        let align = session.scanAlign
        var fromStore: [Double]?
        if session.cachedLayout == nil, align == nil, let store = session.store, !session.contentHash.isEmpty {
            let hash = session.contentHash, n = pdf.pageCount
            fromStore = session.openTrace.phase("布局读库") { try? store.pageHeights(contentHash: hash, pageCount: n) }
        }
        var source = "现算"
        if let cached = session.cachedLayout {
            lay = cached
            source = "会话缓存"
        } else if let align {
            lay = PageLayout(heights: align.heights(refWidth: Double(PageLayout.refWidth)).map { CGFloat($0) })
            source = "对齐参数"
        } else if let hs = fromStore {
            lay = PageLayout(heights: hs.map { CGFloat($0) })
            source = "库里页高"
        } else {
            lay = session.openTrace.phase("布局计算", detail: "\(pdf.pageCount)页") { PageLayout(doc: pdf) }
            if let store = session.store, !session.contentHash.isEmpty {
                let hash = session.contentHash, hs = lay.heights.map { Double($0) }
                Task.detached(priority: .utility) { try? store.savePageHeights(contentHash: hash, heights: hs) }
            }
        }
        session.cachedLayout = lay
        // 页高来源对不上 PDF 的页数 = 位置换算的基准本身就是错的（比如缓存串到了上一篇），
        // 进度排查时第一眼要看的就是这条。
        DiagLog.progress("布局 来源=\(source) \(lay.pageCount)页(PDF \(pdf.pageCount)页)"
            + String(format: " 总高=%.0f ", Double(lay.totalHeight))
            + (lay.pageCount != pdf.pageCount ? "⚠️页数对不上 " : "")
            + DiagLog.doc(session.documentId, session.title))
        return lay
    }

    /// 按当前 `fitBasis` / 页边摆文档视图与所有已实化的页。调用方负责包 CATransaction（或本来就在无动画图层上）。
    func layoutDocument() {
        guard let layout = pageLayout else { return }
        let docW = fitBasis * CGFloat(1 + 2 * canvasMargin)
        let docH = layout.totalHeight * ds
        setDocumentSize(CGSize(width: docW, height: docH))
        let m = marginDoc
        for (i, g) in groups { g.place(frame: pageFrame(i), margin: m) }
        layoutOverlay()
    }

    // MARK: 实化

    /// 按当前可见区（活跃窗口上下各多一屏）决定哪些页要有图层；变了才增删。返回实化范围。
    @discardableResult
    func updateRealized() -> ClosedRange<Int> {
        guard let layout = pageLayout, didSetup else { return realized }
        let b = visibleDocRect
        let d = max(0.0001, ds)
        // 非活跃窗口只实化可见页、图也只留可见页（多窗口内存，2026-09-10 定）
        let buffer = isActiveWindow ? b.height : 0
        let visible = layout.pageRange(fromDocY: (b.minY - buffer) / d, toDocY: (b.maxY + buffer) / d)
        let zooming = isZooming
        // 缩放中只扩不缩、带上界（`RealizeRange.next`）；不在缩放时更新留图范围
        let range = RealizeRange.next(visible: visible, current: realized, zooming: zooming)
        if !zooming { keepRange = RealizeRange.keep(visible: visible, active: isActiveWindow) }
        if range != realized || !didRealize {
            let old: ClosedRange<Int>? = didRealize ? realized : nil
            didRealize = true
            realize(range, evict: !zooming)
            kickBaseRenders()
            // 标记层只补新进来的页：原来就在的页内容没变。缩放中尤其不能整排重画——范围每隔几帧就扩一次，
            // 每次都把所有页的高亮按当前倍率在主线程上重画一遍（停下后 `settleRender` 会按新倍率统一重画）
            refreshMarks(pages: old.map { o in Set(range.filter { !o.contains($0) }) })
            if session.ocrEnabled { session.enqueueOCR(Array(range)) }
        }
        refreshResizedInk()   // 页框变了的（重排 / 画板页边）整页笔迹按新尺寸重画
        // 顶端页 → 当前页（跟随别处时停更，平板与进度依赖它；重排途中 / 缩放中不会走到这里之外的上报）
        if !follower.isSuppressing {
            let page = layout.locate(docY: topDocY).page
            if session.currentPageIndex != page { session.currentPageIndex = page }
        }
        return range
    }

    private func realize(_ range: ClosedRange<Int>, evict: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, g) in groups where !range.contains(i) {
            Probe.hit(.realizeDrop)   // 拆掉一页的图层组（缩放中不该来：只扩不缩）
            g.removeFromSuperlayer()
            g.reset()
            groups.removeValue(forKey: i)
            pool.append(g)
        }
        let strokes = session.visibleStrokesByPage(in: range)
        let live = session.liveStroke
        let m = marginDoc
        for i in range where groups[i] == nil {
            Probe.hit(.realizeAdd)   // 新建（或从池里取）一页的图层组
            let g = pool.popLast() ?? PageLayerGroup()
            g.paper.backgroundColor = paperColor
            g.place(frame: pageFrame(i), margin: m)
            g.image.contents = images[i]
            if let t = tiles[i] { g.setTile(t.normRect, image: t.image) }
            configureInkLayer(g.ink, strokes: strokes[i] ?? [], background: inkRendersInBackground(page: i))
            updateLive(g, strokes: live.flatMap { $0.page == i ? [$0] : nil } ?? [])
            pageHostLayer?.addSublayer(g)
            groups[i] = g
        }
        realized = range
        if evict {
            for k in images.keys where !keepRange.contains(k) { releaseImage(page: k) }
            for k in tiles.keys where !range.contains(k) { tiles.removeValue(forKey: k) }
        }
        CATransaction.commit()
    }

    // MARK: 笔迹层

    /// 笔迹层的像素密度：屏幕倍率 × 缩放，封顶（一页笔迹位图最多约 1600 万像素 ≈ 64MB）。
    /// 更高倍率下笔迹会比页图略糊——整页一张位图的代价，真要清得换视口贴片那一套（记在方案风险里）。
    func inkContentsScale(for size: CGSize) -> CGFloat {
        let want = backingScale * max(1, zoom)
        let cap = (16_000_000 / max(1, size.width * size.height)).squareRoot()
        return max(1, min(want, cap))
    }

    /// 这一页的整页笔迹该不该放后台画好再换上：缩放中，或离视口还远（视口上下各多半屏之外——前台窗口的实化范围比视口多一屏，
    /// 滚到它之前有半屏的时间画完）。当场画一整页（几百万像素）在主线程上每页要几十毫秒（2026-12-05 自测 `scrollInk`：
    /// 连续滚过写满字的页，主线程最长一拍 91ms）。马上要露面的页当场画，别让页出来了笔迹晚到。
    /// 只看「马上要看到」而不是「在视口里」：页与页之间有空隙，视口边刚进空隙时下一页就实化了，其实还没露面（放后台会晚到）。
    func inkRendersInBackground(page i: Int) -> Bool {
        if isZooming { return true }
        let vis = visibleDocRect
        let soon = vis.insetBy(dx: 0, dy: -vis.height / 2)
        return !pageFrame(i).intersects(soon)
    }

    /// 页框变了（重排 / 换基准 / 画板页边）、整页笔迹层还是按旧尺寸画的：按新尺寸重画，规矩同 `realize`（`inkRendersInBackground`）。
    /// 每次算完实化范围都过一遍（`updateRealized` 末尾），没变的页只比一下尺寸。
    func refreshResizedInk() {
        for (i, g) in groups where g.ink.needsResize {
            configureInkLayer(g.ink, strokes: g.ink.strokes, background: inkRendersInBackground(page: i))
        }
    }

    /// - background: 在后台画好再换上（缩放中新露出来的页、视口外提前实化的页：当场画会掉帧）。落笔 / 擦除这些要立刻看到的走默认的当场画。
    /// 已经画着的笔迹后面只多了几笔（收笔、平板上行一笔）、清晰度没变 → 只补画这几笔（`PageInkLayer.append`）。
    func configureInkLayer(_ l: PageInkLayer, strokes: [InkStroke], background: Bool = false) {
        let scale = inkContentsScale(for: l.bounds.size)
        let sameScale = abs(l.targetScale - scale) <= 0.01
        guard l.strokes != strokes || !sameScale || l.needsResize else { return }
        let old = l.strokes
        if !background, sameScale, !l.needsResize, l.paintBox == nil, !old.isEmpty, strokes.count > old.count, strokes.starts(with: old) {
            l.append(Array(strokes[old.count...]), scale: scale)
            return
        }
        l.strokes = strokes
        if strokes.isEmpty {
            l.clear(scale: scale)
        } else if background {
            l.redrawInBackground(scale: scale)
        } else {
            l.redraw(scale: scale)
        }
    }

    /// 笔迹层与「正在写」那层的刷新（清理方案第 78 项 / RD D6：原来两条订阅各写一个函数、各自兜着对方没轮到的情况，
    /// 现在两条订阅都调这一个，交接规则只在这里）。全部在同一次提交里：屏幕刷新落在中间也不会有一帧对不上（2026-12-05）。
    /// - `.strokes`：会话笔迹变了（落笔收尾 / 擦除 / 平板上行 / 框选提交 / 按页窗口装卸）——只重画真的变了的页；
    ///   正在写那层上的那一笔已收笔、进了整页层 → 清掉它（还没进整页层就留着，免得闪一下）。
    /// - `.live`：正在写的那一笔变了（平板 / 本机）——只重画它所在那一页的那层；换掉 / 清空上一笔时，上一笔若已收笔、
    ///   整页层却还没画上它（会话笔迹那条订阅还没轮到）→ 先把整页层更新了。
    enum InkChange { case strokes, live }

    func syncInk(_ change: InkChange) {
        guard didSetup else { return }
        let live = session.liveStroke
        var byPage: [Int: [InkStroke]]?
        func strokes(on i: Int) -> [InkStroke] {
            if byPage == nil { byPage = session.visibleStrokesByPage(in: realized) }
            return byPage?[i] ?? []
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, g) in groups {
            switch change {
            case .strokes:
                let new = strokes(on: i)
                // 自测 `inkHandoff`：有笔从整页层里消失 = 那一帧这笔不在屏幕上（2026-12-05 用户报「写几笔就有一笔闪一下」）
                if Probe.enabled {
                    let gone = Set(g.ink.strokes.map(\.id)).subtracting(new.map(\.id))
                    if !gone.isEmpty { Probe.hit(.inkStrokeGone, gone.count) }
                }
                configureInkLayer(g.ink, strokes: new)
                if let l = g.live.strokes.first, live?.id != l.id, new.contains(where: { $0.id == l.id }) {
                    g.live.strokes = []
                    g.layoutLive(scale: g.live.contentsScale)
                    g.live.contents = nil
                }
            case .live:
                let want: [InkStroke] = live.flatMap { $0.page == i ? [$0] : nil } ?? []
                if want.isEmpty && g.live.strokes.isEmpty { continue }
                if let prev = g.live.strokes.first, want.first?.id != prev.id {
                    if g.ink.isRenderingInBackground { Probe.hit(.liveHandoffInkPending) }
                    if !g.ink.strokes.contains(where: { $0.id == prev.id }), session.strokes.contains(where: { $0.id == prev.id }) {
                        Probe.hit(.liveHandoffMissing)
                        configureInkLayer(g.ink, strokes: strokes(on: i))
                    }
                }
                updateLive(g, strokes: want)
            }
        }
        CATransaction.commit()
    }

    /// 「正在写」那层换成这几笔（实化新页与 `syncInk(.live)` 共用）：**先**定外框（只占这一笔、起点在整像素上，`PageLayerGroup.layoutLive`），
    /// **再**标记重画——原来实化时走 `configureInkLayer` 当场按整页出一张图，之后才缩到外框（清理方案 P0-31，自测 `liveOnNewPage`）。
    private func updateLive(_ g: PageLayerGroup, strokes want: [InkStroke]) {
        g.live.strokes = want
        // 密度按整层（= 已落笔迹层）算：按这一小块算会比落笔后清楚，收笔那一下看得出变糊
        let scale = inkContentsScale(for: g.ink.bounds.size)
        g.layoutLive(scale: scale)
        if abs(g.live.contentsScale - scale) > 0.01 { g.live.contentsScale = scale }
        if want.isEmpty { g.live.contents = nil } else { g.live.setNeedsDisplay() }
    }

    /// 缩放停下后：笔迹层按新倍率重画一次（由糊变清）。已落的笔迹在后台画、画好再换（先糊一会儿，见
    /// `PageInkLayer.redrawInBackground`），从当前页往两边排；正在写的那一笔只有一条，照旧当场画。
    func refreshInkScale() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for i in Self.centerOutOrder(center: session.currentPageIndex, bounds: realized) {
            guard let g = groups[i] else { continue }
            if !g.ink.strokes.isEmpty {
                let s = inkContentsScale(for: g.ink.bounds.size)
                if abs(g.ink.targetScale - s) > 0.01 { g.ink.redrawInBackground(scale: s) }
            }
            if !g.live.strokes.isEmpty {
                let s = inkContentsScale(for: g.ink.bounds.size)   // 正在写那层只占这一笔的外框，密度按整层算
                if abs(g.live.targetScale - s) > 0.01 { g.live.redraw(scale: s) }
            }
        }
        CATransaction.commit()
    }
}
